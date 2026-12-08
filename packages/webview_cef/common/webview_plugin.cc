#include "webview_plugin.h"

#ifdef OS_MAC
#include <include/wrapper/cef_library_loader.h>
#endif

#include <math.h>
#include <memory>
#include <chrono>
#include <thread>
#include <iostream>
#include <unordered_map>

// Holds m_renderersMutex for the rest of the scope on Linux; nothing on macOS
// and Windows, which keep their renderers as they always have.
#ifdef __linux__
#define LOCK_RENDERERS() \
	std::lock_guard<std::recursive_mutex> renderers_lock(m_renderersMutex)
#else
#define LOCK_RENDERERS() \
	do { \
	} while (false)
#endif

namespace webview_cef {
	CefMainArgs mainArgs;
	CefRefPtr<WebviewApp> app;
	CefString userAgent;
	bool isCefInitialized = false;
	// CefShutdown() is one-way, and the plugin outlives it: the host quits CEF
	// first (its helpers are our children), then Flutter tears the widget tree
	// down, so a webview's own dispose() — a "close" call — arrives afterwards.
	// Every entry point back into CEF is gated on this, because the libcef
	// wrapper checks it (shutdown_checker::AssertNotShutdown) and aborts the
	// process, and the calls that are not checked are plain undefined behaviour.
	bool isCefShutdown = false;

	bool cefIsShutdown() { return isCefShutdown; }
#ifdef OS_MAC
	std::string g_macSubprocessPath;
	std::string g_macFrameworkDirPath;
	std::string g_macMainBundlePath;
	std::string g_macRootCachePath;

	void setMacCEFPaths(const std::string& subprocessPath,
	                    const std::string& frameworkDirPath,
	                    const std::string& mainBundlePath) {
		g_macSubprocessPath = subprocessPath;
		g_macFrameworkDirPath = frameworkDirPath;
		g_macMainBundlePath = mainBundlePath;
	}

	void setMacRootCachePath(const std::string& rootCachePath) {
		g_macRootCachePath = rootCachePath;
	}
#else
	std::wstring g_rootCachePath;

	void setRootCachePath(const std::wstring& rootCachePath) {
		g_rootCachePath = rootCachePath;
	}
#endif

	WebviewPlugin::WebviewPlugin() {
		m_handler = new WebviewHandler();
        }

    WebviewPlugin::~WebviewPlugin() {
		uninitCallback();
		m_handler->CloseAllBrowsers(true);
		m_handler = nullptr;
		LOCK_RENDERERS();
		if(!m_renderers.empty()){
			m_renderers.clear();
		}
	}

	void WebviewPlugin::initCallback() {
		if (!m_init)
		{
			m_handler->onPaintCallback = [=, this](int browserId, const void* buffer, int32_t width, int32_t height) {
				// A reference of its own: a close on another thread may drop
				// the map's while this frame is still being copied.
				std::shared_ptr<WebviewTexture> renderer;
				{
					LOCK_RENDERERS();
					auto it = m_renderers.find(browserId);
					if (it != m_renderers.end()) {
						renderer = it->second;
					}
				}
				if (renderer != nullptr) {
					renderer->onFrame(buffer, width, height);
				}
			};

			m_handler->onAcceleratedPaintCallback = [=, this](int browserId, const void* sharedHandle, int32_t width, int32_t height, int32_t format) {
				if (m_renderers.find(browserId) != m_renderers.end() && m_renderers[browserId] != nullptr) {
					m_renderers[browserId]->onAcceleratedFrame(sharedHandle, width, height, format);
				}
			};

			m_handler->onTooltipEvent = [=, this](int browserId, std::string text) {
				if (m_invokeFunc) {
					WValue* bId = webview_value_new_int(browserId);
					WValue* wText = webview_value_new_string(const_cast<char*>(text.c_str()));
					WValue* retMap = webview_value_new_map();
					webview_value_set_string(retMap, "browserId", bId);
					webview_value_set_string(retMap, "text", wText);
					m_invokeFunc("onTooltip", retMap);
					webview_value_unref(bId);
					webview_value_unref(wText);
					webview_value_unref(retMap);
				}
			};

			m_handler->onCursorChangedEvent = [=, this](int browserId, int type) {
				if(m_invokeFunc){
					WValue* bId = webview_value_new_int(browserId);
					WValue* wType = webview_value_new_int(type);
					WValue* retMap = webview_value_new_map();
					webview_value_set_string(retMap, "browserId", bId);
					webview_value_set_string(retMap, "type", wType);
					m_invokeFunc("onCursorChanged", retMap);
					webview_value_unref(bId);
					webview_value_unref(wType);
					webview_value_unref(retMap);
				}
			};

			m_handler->onConsoleMessageEvent = [=, this](int browserId, int level, std::string message, std::string source, int line){
				if(m_invokeFunc){
					WValue* bId = webview_value_new_int(browserId);
					WValue* wLevel = webview_value_new_int(level);
					WValue* wMessage = webview_value_new_string(const_cast<char*>(message.c_str()));
					WValue* wSource = webview_value_new_string(const_cast<char*>(source.c_str()));
					WValue* wLine = webview_value_new_int(line);
					WValue* retMap = webview_value_new_map();
					webview_value_set_string(retMap, "browserId", bId);
					webview_value_set_string(retMap, "level", wLevel);
					webview_value_set_string(retMap, "message", wMessage);
					webview_value_set_string(retMap, "source", wSource);
					webview_value_set_string(retMap, "line", wLine);
					m_invokeFunc("onConsoleMessage", retMap);
					webview_value_unref(bId);
					webview_value_unref(wLevel);
					webview_value_unref(wMessage);
					webview_value_unref(wSource);
					webview_value_unref(wLine);
					webview_value_unref(retMap);
				}
			};

			m_handler->onUrlChangedEvent = [=, this](int browserId, std::string url)
			{
				if (m_invokeFunc)
				{
					WValue* bId = webview_value_new_int(browserId);
					WValue* wUrl = webview_value_new_string(const_cast<char*>(url.c_str()));
					WValue* retMap = webview_value_new_map();
					webview_value_set_string(retMap, "browserId", bId);
					webview_value_set_string(retMap, "url", wUrl);
					m_invokeFunc("urlChanged", retMap);
					webview_value_unref(bId);
					webview_value_unref(wUrl);
					webview_value_unref(retMap);
				}
			};

			m_handler->onTitleChangedEvent = [=, this](int browserId, std::string title)
			{
				if (m_invokeFunc)
				{
					WValue* bId = webview_value_new_int(browserId);
					WValue* wTitle = webview_value_new_string(const_cast<char*>(title.c_str()));
					WValue* retMap = webview_value_new_map();
					webview_value_set_string(retMap, "browserId", bId);
					webview_value_set_string(retMap, "title", wTitle);
					m_invokeFunc("titleChanged", retMap);
					webview_value_unref(bId);
					webview_value_unref(wTitle);
					webview_value_unref(retMap);
				}
			};

			m_handler->onJavaScriptChannelMessage = [=, this](std::string channelName, std::string message, std::string callbackId, int browserId, std::string frameId)
			{
				if (m_invokeFunc)
				{
					WValue* retMap = webview_value_new_map();
					WValue* channel = webview_value_new_string(const_cast<char*>(channelName.c_str()));
					WValue* msg = webview_value_new_string(const_cast<char*>(message.c_str()));
					WValue* cbId = webview_value_new_string(const_cast<char*>(callbackId.c_str()));
					WValue* bId = webview_value_new_int(browserId);
					WValue* fId = webview_value_new_string(const_cast<char*>(frameId.c_str()));
					webview_value_set_string(retMap, "channel", channel);
					webview_value_set_string(retMap, "message", msg);
					webview_value_set_string(retMap, "callbackId", cbId);
					webview_value_set_string(retMap, "browserId", bId);
					webview_value_set_string(retMap, "frameId", fId);
					m_invokeFunc("javascriptChannelMessage", retMap);
					webview_value_unref(retMap);
					webview_value_unref(channel);
					webview_value_unref(msg);
					webview_value_unref(cbId);
					webview_value_unref(bId);
					webview_value_unref(fId);
				}
			};

			m_handler->onFocusedNodeChangeMessage = [=, this](int nBrowserId, bool bEditable)
			{
				// Track editable focus per browser so the platform layer can route
				// raw character keys to the OS IME while a web input is focused
				// (the IME/delta path handles text). Focus moving to a new node
				// also ends any prior composition for that browser.
				{
					LOCK_RENDERERS();
					auto rit = m_renderers.find(nBrowserId);
					if (rit != m_renderers.end() && rit->second) {
						rit->second->editableFocused = bEditable;
						rit->second->composing = false;
					}
				}
				if (m_invokeFunc)
				{
					WValue* bId = webview_value_new_int(int64_t(nBrowserId));
					WValue* editable = webview_value_new_bool(bEditable);
					WValue* retMap = webview_value_new_map();
					webview_value_set_string(retMap, "browserId", bId);
					webview_value_set_string(retMap, "editable", editable);
					m_invokeFunc("onFocusedNodeChangeMessage", retMap);
					webview_value_unref(bId);
					webview_value_unref(editable);
					webview_value_unref(retMap);
				}
			};

			m_handler->onImeCompositionRangeChangedMessage = [=, this](int nBrowserId, int32_t x, int32_t y, int32_t height)
			{
				if (m_invokeFunc)
				{
					WValue* bId = webview_value_new_int(nBrowserId);
					WValue* retMap = webview_value_new_map();
					WValue* xValue = webview_value_new_int(x);
					WValue* yValue = webview_value_new_int(y);
					WValue* hValue = webview_value_new_int(height);
					webview_value_set_string(retMap, "browserId", bId);
					webview_value_set_string(retMap, "x", xValue);
					webview_value_set_string(retMap, "y", yValue);
					webview_value_set_string(retMap, "height", hValue);
					m_invokeFunc("onImeCompositionRangeChangedMessage", retMap);
					webview_value_unref(bId);
					webview_value_unref(xValue);
					webview_value_unref(yValue);
					webview_value_unref(hValue);
					webview_value_unref(retMap);
				}
			};


            m_handler->onLoadStart = [=, this](int nBrowserId, std::string urlId)
            {
                if (m_invokeFunc)
                {
                    WValue* bId = webview_value_new_int(nBrowserId);
                    WValue* uId = webview_value_new_string(const_cast<char*>(urlId.c_str()));
                    WValue* retMap = webview_value_new_map();
                    webview_value_set_string(retMap, "browserId", bId);
                    webview_value_set_string(retMap, "urlId", uId);
                    m_invokeFunc("onLoadStart", retMap);
                    webview_value_unref(bId);
                    webview_value_unref(uId);
                    webview_value_unref(retMap);
                }
            };

            m_handler->onLoadEnd = [=, this](int nBrowserId, std::string urlId)
            {
                if (m_invokeFunc)
                {
                    WValue* bId = webview_value_new_int(nBrowserId);
                    WValue* uId = webview_value_new_string(const_cast<char*>(urlId.c_str()));
                    WValue* retMap = webview_value_new_map();
                    webview_value_set_string(retMap, "browserId", bId);
                    webview_value_set_string(retMap, "urlId", uId);
                    m_invokeFunc("onLoadEnd", retMap);
                    webview_value_unref(bId);
                    webview_value_unref(uId);
                    webview_value_unref(retMap);
                }
            };

			m_init = true;
		}
	}

	void WebviewPlugin::uninitCallback(){
		m_handler->onPaintCallback = nullptr;
		m_handler->onAcceleratedPaintCallback = nullptr;
		m_handler->onTooltipEvent = nullptr;
		m_handler->onCursorChangedEvent = nullptr;
		m_handler->onConsoleMessageEvent = nullptr;
		m_handler->onUrlChangedEvent = nullptr;
		m_handler->onTitleChangedEvent = nullptr;
		m_handler->onJavaScriptChannelMessage = nullptr;
		m_handler->onFocusedNodeChangeMessage = nullptr;
		m_handler->onImeCompositionRangeChangedMessage = nullptr;
		m_init = false;
	}


    void WebviewPlugin::HandleMethodCall(std::string name, WValue* values, std::function<void(int ,WValue*)> result) {
		if (isCefShutdown) {
			// Answer, never reach into CEF. "close" lands here on every quit:
			// the host shuts CEF down first and the webviews dispose after.
			// CEF cannot be re-initialized in the same process either, so
			// "init" is equally dead.
#ifdef OS_MAC
			result(0, nullptr);
#else
			// Windows maps 0 to NotImplemented, which Dart raises as a
			// MissingPluginException on every quit; a null success is the
			// same answer macOS gives for 0.
			result(1, nullptr);
#endif
			return;
		}
		if (name.compare("init") == 0){
			if(!isCefInitialized){
				if(values != nullptr){
					userAgent = CefString(webview_value_get_string(values));
				}
				startCEF();
			}
			initCallback();
			result(1, nullptr);
		}
		else if (name.compare("quit") == 0) {
			//only call this method when you want to quit the app
			// Nothing to quit until "init" has run, and a host quitting with no
			// webview ever shown is ordinary: CEF only comes up when the first
			// one is created.
			if (isCefInitialized) {
				// Browsers must be gone before CefShutdown(): a
				// CefRefPtr<CefBrowser> still held at that point is a wrapper
				// whose release lands in a library that has already torn itself
				// down.
				m_handler->CloseAllBrowsers(true);
				{
					LOCK_RENDERERS();
					m_renderers.clear();
				}
				uninitCallback();
#ifdef OS_MAC
				// The close is asynchronous and nothing else drives CEF here
				// (external_message_pump), so give it a bounded chance to land
				// before the shutdown.
				for (int i = 0; i < 10; i++) {
					CefDoMessageLoopWork();
				}
#else
				// Windows runs CEF on its own thread
				// (multi_threaded_message_loop), where CefDoMessageLoopWork()
				// must not be called; that thread lands the close by itself.
				// Give it the same bounded chance.
				std::this_thread::sleep_for(std::chrono::milliseconds(200));
#endif
				stopCEF();
			}
			result(1, nullptr);
		}
		else if (name.compare("create") == 0) {
			// Either the URL alone, or [url, dpi, width, height] to create
			// the browser at its real size and scale.
			std::string url;
			float dpi = 1.0f;
			int width = 1;
			int height = 1;
			if (webview_value_get_type(values) == Webview_Value_Type_List
				&& webview_value_get_len(values) >= 4) {
				url = webview_value_get_string(webview_value_get_list_value(values, 0));
				dpi = (float)webview_value_get_double(webview_value_get_list_value(values, 1));
				width = (int)std::round(webview_value_get_double(webview_value_get_list_value(values, 2)));
				height = (int)std::round(webview_value_get_double(webview_value_get_list_value(values, 3)));
			} else {
				url = webview_value_get_string(values);
			}
			m_handler->createBrowser(url, [=, this](int browserId) {
				std::shared_ptr<WebviewTexture> renderer = m_createTextureFunc();
				{
					LOCK_RENDERERS();
					m_renderers[browserId] = renderer;
				}
				WValue	*response = webview_value_new_list();
				webview_value_append(response, webview_value_new_int(browserId));
				webview_value_append(response, webview_value_new_int(renderer->textureId));
				result(1, response);
				webview_value_unref(response);
			}, dpi, width, height);
		}
		else if (name.compare("close") == 0) {
			int browserId = int(webview_value_get_int(values));
			m_handler->closeBrowser(browserId);
			{
				LOCK_RENDERERS();
				if(m_renderers.find(browserId) != m_renderers.end() && m_renderers[browserId] != nullptr) {
					m_renderers[browserId].reset();
				}
			}
			result(1, nullptr);
		}
		else if (name.compare("loadUrl") == 0) {
			int browserId = int(webview_value_get_int(webview_value_get_list_value(values, 0)));
			const auto url = webview_value_get_string(webview_value_get_list_value(values, 1));
			if(url != nullptr){
				m_handler->loadUrl(browserId, url);
				result(1, nullptr);
			}
		}
		else if (name.compare("setSize") == 0) {
			int browserId = int(webview_value_get_int(webview_value_get_list_value(values, 0)));
			const auto dpi = webview_value_get_double(webview_value_get_list_value(values, 1));
			const auto width = webview_value_get_double(webview_value_get_list_value(values, 2));
			const auto height = webview_value_get_double(webview_value_get_list_value(values, 3));
			m_handler->changeSize(browserId, (float)dpi, (int)std::round(width), (int)std::round(height));
			result(1, nullptr);
		}
		else if (name.compare("cursorClickDown") == 0 
			|| name.compare("cursorClickUp") == 0 
			|| name.compare("cursorMove") == 0 
			|| name.compare("cursorDragging") == 0) {
			result(cursorAction(values, name), nullptr);
		}
		else if (name.compare("setScrollDelta") == 0) {
			int browserId = int(webview_value_get_int(webview_value_get_list_value(values, 0)));
			auto x = webview_value_get_int(webview_value_get_list_value(values, 1));
			auto y = webview_value_get_int(webview_value_get_list_value(values, 2));
			auto deltaX = webview_value_get_int(webview_value_get_list_value(values, 3));
			auto deltaY = webview_value_get_int(webview_value_get_list_value(values, 4));
			m_handler->sendScrollEvent(browserId, (int)x, (int)y, (int)deltaX, (int)deltaY);
			result(1, nullptr);
		}
		else if (name.compare("goForward") == 0) {
			int browserId = int(webview_value_get_int(values));
			m_handler->goForward(browserId);
			result(1, nullptr);
		}
		else if (name.compare("goBack") == 0) {
			int browserId = int(webview_value_get_int(values));
			m_handler->goBack(browserId);
			result(1, nullptr);
		}
		else if (name.compare("reload") == 0) {
			int browserId = int(webview_value_get_int(values));
			m_handler->reload(browserId);
			result(1, nullptr);
		}
		else if (name.compare("reloadIgnoreCache") == 0) {
			int browserId = int(webview_value_get_int(values));
			m_handler->reloadIgnoreCache(browserId);
			result(1, nullptr);
		}
		else if (name.compare("clearBrowsingData") == 0) {
			int browserId = int(webview_value_get_int(webview_value_get_list_value(values, 0)));
			const auto origin = webview_value_get_string(webview_value_get_list_value(values, 1));
			if (origin != nullptr) {
				m_handler->clearBrowsingData(browserId, origin);
				result(1, nullptr);
			}
		}
		else if (name.compare("captureScreenshot") == 0) {
			int browserId = int(webview_value_get_int(values));
			// Answers with null rather than an error on failure: the platform
			// layers map an error differently, and null is the same on all three.
			m_handler->captureScreenshot(browserId, [=](const std::string& data) {
				if (data.empty()) {
					result(1, nullptr);
					return;
				}
				WValue* response = webview_value_new_string(const_cast<char*>(data.c_str()));
				result(1, response);
				webview_value_unref(response);
			});
		}
		else if (name.compare("openDevTools") == 0) {
			int browserId = int(webview_value_get_int(values));
			m_handler->openDevTools(browserId);
			result(1, nullptr);
		}
		else if (name.compare("imeSetComposition") == 0) {
			int browserId = int(webview_value_get_int(webview_value_get_list_value(values, 0)));
			const auto text = webview_value_get_string(webview_value_get_list_value(values, 1));
			// Non-empty preedit → composition active; empty preedit means the IME
			// cleared it (e.g. the user deleted the last composing letter).
			setComposingForBrowser(browserId, text != nullptr && text[0] != '\0');
			m_handler->imeSetComposition(browserId, text);
			result(1, nullptr);
		} 
		else if (name.compare("imeCommitText") == 0) {
			int browserId = int(webview_value_get_int(webview_value_get_list_value(values, 0)));
			const auto text = webview_value_get_string(webview_value_get_list_value(values, 1));
			// Commit ends the active composition.
			setComposingForBrowser(browserId, false);
			m_handler->imeCommitText(browserId, text);
			result(1, nullptr);
		} 
		else if (name.compare("setClientFocus") == 0) {
			int browserId = int(webview_value_get_int(webview_value_get_list_value(values, 0)));
			LOCK_RENDERERS();
			if (m_renderers.find(browserId) != m_renderers.end() && m_renderers[browserId] != nullptr) {
				bool focused = webview_value_get_bool(webview_value_get_list_value(values, 1));
				m_renderers[browserId].get()->isFocused = focused;
				// Losing focus ends any composition: the OS IME drops marked text,
				// but CEF's SetFocus(false) does not blur the DOM node, so no
				// FocusedNodeChanged fires to clear it — a stale flag would then
				// mis-route the first keys after the webview is refocused.
				if (!focused) {
					m_renderers[browserId].get()->composing = false;
				}
				m_handler->setClientFocus(browserId, focused);
			}
			result(1, nullptr);
		}
		else if(name.compare("setCookie") == 0){
			const auto domain = webview_value_get_string(webview_value_get_list_value(values, 0));
			const auto key = webview_value_get_string(webview_value_get_list_value(values, 1));
			const auto value = webview_value_get_string(webview_value_get_list_value(values, 2));
			m_handler->setCookie(domain, key, value);
			result(1, nullptr);
		}
		else if (name.compare("deleteCookie") == 0) {
			const auto domain = webview_value_get_string(webview_value_get_list_value(values, 0));
			const auto key = webview_value_get_string(webview_value_get_list_value(values, 1));
			m_handler->deleteCookie(domain, key);
			result(1, nullptr);
		}
		else if (name.compare("visitAllCookies") == 0) {
			m_handler->visitAllCookies([=](std::map<std::string, std::map<std::string, std::string>> cookies){
				WValue* retMap = webview_value_new_map();
				for (auto &cookie : cookies)
				{
					WValue* tempMap = webview_value_new_map();
					for (auto &c : cookie.second)
					{
						WValue * val = webview_value_new_string(const_cast<char *>(c.second.c_str()));
						webview_value_set_string(tempMap, c.first.c_str(), val);
						webview_value_unref(val);
					}
					webview_value_set_string(retMap, cookie.first.c_str(), tempMap);
					webview_value_unref(tempMap);
				}
				result(1, retMap);	
				webview_value_unref(retMap);
			});
		}
		else if (name.compare("visitUrlCookies") == 0) {
			const auto domain = webview_value_get_string(webview_value_get_list_value(values, 0));
			const auto isHttpOnly = webview_value_get_bool(webview_value_get_list_value(values, 1));
			m_handler->visitUrlCookies(domain, isHttpOnly,[=](std::map<std::string, std::map<std::string, std::string>> cookies){
				WValue* retMap = webview_value_new_map();
				for (auto &cookie : cookies)
				{
					WValue* tempMap = webview_value_new_map();
					for (auto &c : cookie.second)
					{
						WValue * val = webview_value_new_string(const_cast<char *>(c.second.c_str()));
						webview_value_set_string(tempMap, c.first.c_str(), val);
						webview_value_unref(val);
					}
					webview_value_set_string(retMap, cookie.first.c_str(), tempMap);
					webview_value_unref(tempMap);
				}
				result(1, retMap);	
				webview_value_unref(retMap);
			});
		}
		else if(name.compare("setJavaScriptChannels") == 0){
			int browserId = int(webview_value_get_int(webview_value_get_list_value(values, 0)));
			WValue *list = webview_value_get_list_value(values, 1);
			auto len = webview_value_get_len(list);
			std::vector<std::string> channels;
			for(size_t i = 0; i < len; i++){
				auto channel = webview_value_get_string(webview_value_get_list_value(list, i));
				channels.push_back(channel);
			}
			m_handler->setJavaScriptChannels(browserId, channels);
			result(1, nullptr);
		}
		else if (name.compare("sendJavaScriptChannelCallBack") == 0) {
			const auto error = webview_value_get_bool(webview_value_get_list_value(values, 0));
			const auto ret = webview_value_get_string(webview_value_get_list_value(values, 1));
			const auto callbackId = webview_value_get_string(webview_value_get_list_value(values, 2));
			const auto browserId = int(webview_value_get_int(webview_value_get_list_value(values, 3)));
			const auto frameId = webview_value_get_string(webview_value_get_list_value(values, 4));
			m_handler->sendJavaScriptChannelCallBack(error, ret, callbackId, browserId, frameId);
			result(1, nullptr);
		}
		else if(name.compare("executeJavaScript") == 0){
			int browserId = int(webview_value_get_int(webview_value_get_list_value(values, 0)));
			const auto code = webview_value_get_string(webview_value_get_list_value(values, 1));
			m_handler->executeJavaScript(browserId, code);
			result(1, nullptr);
		}
		else if(name.compare("evaluateJavascript") == 0){
			int browserId = int(webview_value_get_int(webview_value_get_list_value(values, 0)));
			const auto code = webview_value_get_string(webview_value_get_list_value(values, 1));
			m_handler->executeJavaScript(browserId, code, [=](CefRefPtr<CefValue> values){
                WValue* retValue;

                if (values == nullptr) {
                    result(1, nullptr);
                    return;
                }

                switch(values->GetType()) {
                    case VTYPE_BOOL:
                        retValue = webview_value_new_bool(values->GetBool());
                        break;
                    case VTYPE_DOUBLE:
                        retValue = webview_value_new_double(values->GetDouble());
                        break;
                    case VTYPE_INT:
                        retValue = webview_value_new_int(values->GetInt());
                        break;
                    case VTYPE_STRING:
                        retValue = webview_value_new_string(values->GetString().ToString().c_str());
                        break;
                    case VTYPE_LIST: {
                        retValue = webview_value_new_list();
                        CefRefPtr<CefListValue> list = values->GetList();
                        
                        if (list) {
                            for (size_t i = 0; i < list->GetSize(); ++i) {
                                CefValueType type = list->GetType(i);
                                CefRefPtr<CefValue> listItem = list->GetValue(i);

                                if (type == VTYPE_INT) {
                                    webview_value_append(retValue, webview_value_new_int(listItem->GetInt()));
                                } else if (type == VTYPE_BOOL) {
                                    webview_value_append(retValue, webview_value_new_bool(listItem->GetBool()));
                                } else if (type == VTYPE_STRING) {
                                    webview_value_append(retValue, webview_value_new_string(listItem->GetString().ToString().c_str()));
                                } else if (type == VTYPE_DOUBLE) {
                                    webview_value_append(retValue, webview_value_new_double(listItem->GetDouble()));
                                } else {
                                    continue;
                                }
                            }
                        }
                        break;
                    }
                    default:
                        // Return null as fallback
                        result(1, nullptr);
                        return;
                }

				result(1, retValue);
				webview_value_unref(retValue);
			});
		}
		else {
			result = 0;
		}
	}

	// The forwarders below are reached from the platform layer rather than the
	// method channel — an IME client, a key monitor, a vblank clock — so each
	// carries its own shutdown gate.
	void WebviewPlugin::imeSetCompositionNative(const std::wstring& text, int cursor)
	{
		if (isCefShutdown) return;
		m_handler->imeSetCompositionNative(text, cursor);
	}

	void WebviewPlugin::imeCommitTextNative(const std::wstring& text)
	{
		if (isCefShutdown) return;
		m_handler->imeCommitTextNative(text);
	}

	void WebviewPlugin::imeFinishCompositionNative()
	{
		if (isCefShutdown) return;
		m_handler->imeFinishComposition();
	}

	bool WebviewPlugin::sendKeyEvent(CefKeyEvent& ev)
	{
		if (isCefShutdown) return false;
		const bool delivered = m_handler->sendKeyEvent(ev);
		if(ev.type == KEYEVENT_RAWKEYDOWN && ev.windows_key_code == 0x7B && (ev.modifiers & EVENTFLAG_CONTROL_DOWN) != 0){
			LOCK_RENDERERS();
			for(auto render : m_renderers){
				// A closed browser keeps its entry with a null renderer.
				if(render.second != nullptr && render.second.get()->isFocused){
					m_handler->openDevTools(render.first);
				}
			}
		}
		return delivered;
	}

	bool WebviewPlugin::sendEditCommand(const std::string& command)
	{
		if (isCefShutdown) return false;
		return m_handler->sendEditCommand(command);
	}

	void WebviewPlugin::setInvokeMethodFunc(std::function<void(std::string, WValue*)> func){
		m_invokeFunc = func;
	}

	void WebviewPlugin::setCreateTextureFunc(std::function<std::shared_ptr<WebviewTexture>()> func)
	{
		m_createTextureFunc = func;
	}
	
	bool WebviewPlugin::getAnyBrowserFocused(){
		LOCK_RENDERERS();
		for(auto render : m_renderers){
			if(render.second != nullptr && render.second.get()->isFocused){
				return true;
			}
		}
		return false;
	}

	int WebviewPlugin::focusedBrowserId(){
		LOCK_RENDERERS();
		for(auto& render : m_renderers){
			if(render.second != nullptr && render.second->isFocused){
				return render.first;
			}
		}
		return -1;
	}

#ifdef __linux__
	std::string WebviewPlugin::focusedSelectedText(){
		if (isCefShutdown) return std::string();
		int id = focusedBrowserId();
		return id < 0 ? std::string() : m_handler->selectedText(id);
	}
#endif

	bool WebviewPlugin::isEditableFocused(){
		LOCK_RENDERERS();
		int id = focusedBrowserId();
		if(id < 0){
			return false;
		}
		auto it = m_renderers.find(id);
		return it != m_renderers.end() && it->second && it->second->editableFocused;
	}

	bool WebviewPlugin::isComposing(){
		LOCK_RENDERERS();
		int id = focusedBrowserId();
		if(id < 0){
			return false;
		}
		auto it = m_renderers.find(id);
		return it != m_renderers.end() && it->second && it->second->composing;
	}

	void WebviewPlugin::setComposingForBrowser(int browserId, bool composing){
		LOCK_RENDERERS();
		auto it = m_renderers.find(browserId);
		if(it != m_renderers.end() && it->second){
			it->second->composing = composing;
		}
	}

	void WebviewPlugin::tickBeginFrame(){
		if (isCefShutdown) return;
		if (m_handler) {
			m_handler->sendExternalBeginFrame();
		}
	}
	
	int WebviewPlugin::cursorAction(WValue *args, std::string name) {
		if (!args || webview_value_get_len(args) != 3) {
			return 0;
		}
		int browserId = int(webview_value_get_int(webview_value_get_list_value(args, 0)));
		int x = int(webview_value_get_int(webview_value_get_list_value(args, 1)));
		int y = int(webview_value_get_int(webview_value_get_list_value(args, 2)));
		if (!x && !y) {
			return 0;
		}
		if (name.compare("cursorClickDown") == 0) {
			m_handler->cursorClick(browserId, x, y, false);
		}
		else if (name.compare("cursorClickUp") == 0) {
			m_handler->cursorClick(browserId, x, y, true);
		}
		else if (name.compare("cursorMove") == 0) {
			m_handler->cursorMove(browserId, x, y, false);
		}
		else if (name.compare("cursorDragging") == 0) {
			m_handler->cursorMove(browserId, x, y, true);
		}
		return 1;
	}

	int initCEFProcesses(CefMainArgs args)
	{
		mainArgs = args;
		return initCEFProcesses();
	}

	int initCEFProcesses()
	{
#ifdef OS_MAC
		CefScopedLibraryLoader loader;
		if(!loader.LoadInMain()) {
			printf("load cef err");
		}
#endif
		// handler = new WebviewHandler();
		app = new WebviewApp();
#ifdef OS_MAC
		// No bundled helper resolved → fall back to single-process so consumers
		// that haven't added the CEF helper apps keep working (mode 3 appends
		// the "single-process" switch in OnBeforeCommandLineProcessing).
		if (g_macSubprocessPath.empty()) {
			app->SetProcessMode(3);
		}
#endif
		return CefExecuteProcess(mainArgs, app, nullptr);
	}

	void startCEF()
	{
		CefSettings cefs;
		cefs.windowless_rendering_enabled = true;
		cefs.no_sandbox = true;
		if(!userAgent.empty()){
			CefString(&cefs.user_agent_product) = userAgent;
		}
		//locale language setting
		//CefString(&cefs.locale) = "zh-CN";
#ifdef OS_MAC
		//cef message loop handle by MainApplication on mac
		cefs.external_message_pump = true;
		// Multi-process: point CEF at the bundled helper executable and the
		// framework. The platform layer fills these from the app bundle.
		if (!g_macSubprocessPath.empty()) {
			CefString(&cefs.browser_subprocess_path) = g_macSubprocessPath;
		}
		if (!g_macFrameworkDirPath.empty()) {
			CefString(&cefs.framework_dir_path) = g_macFrameworkDirPath;
		}
		if (!g_macMainBundlePath.empty()) {
			CefString(&cefs.main_bundle_path) = g_macMainBundlePath;
		}
		// Unset, this defaults to ~/Library/Application Support/CEF/User Data —
		// the same directory for every CEF app that also left it unset, and the
		// one holding SingletonLock/SingletonCookie/SingletonSocket. Sharing it
		// is what CEF warns about as "unintended process singleton behavior".
		// cache_path stays empty, so the HTTP cache is still in-memory only.
		if (!g_macRootCachePath.empty()) {
			CefString(&cefs.root_cache_path) = g_macRootCachePath;
		}
#else
		//cef message run in another thread on windows/linux
		cefs.multi_threaded_message_loop = true;
		// See setRootCachePath: without it every CEF app on the machine that
		// also left it unset shares one directory and its singleton lock.
		if (!g_rootCachePath.empty()) {
			CefString(&cefs.root_cache_path) = g_rootCachePath;
		}
#endif
		isCefInitialized = CefInitialize(mainArgs, cefs, app.get(), nullptr);
	}

	void doMessageLoopWork(){
		if (isCefShutdown) {
			return;
		}
		CefDoMessageLoopWork();
	}

	void SwapBufferFromBgraToRgba(void* _dest, const void* _src, int width, int height) {
		int32_t* dest = (int32_t*)_dest;
		int32_t* src = (int32_t*)_src;
		int32_t rgba;
		int32_t bgra;
		int length = width * height;
		for (int i = 0; i < length; i++) {
			bgra = src[i];
			// BGRA in hex = 0xAARRGGBB.
			rgba = (bgra & 0x00ff0000) >> 16 // Red >> Blue.
				| (bgra & 0xff00ff00) // Green Alpha.
				| (bgra & 0x000000ff) << 16; // Blue >> Red.
			dest[i] = rgba;
		}
	}

    void stopCEF()
    {
		// CefShutdown() without a CefInitialize() is as undefined as calling in
		// after one, and both are reachable: the host can quit before any
		// webview existed, and it can quit twice.
		if (!isCefInitialized || isCefShutdown) {
			return;
		}
		// Set before, not after: CefShutdown() runs pending work, and anything
		// that reaches back in from there must already see CEF as gone.
		isCefShutdown = true;
		CefShutdown();
    }
}
