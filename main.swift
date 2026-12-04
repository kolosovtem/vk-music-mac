// Музыка VK для Mac
// Плеер VK Музыки в строке меню macOS.
// Разработано produmano.kg - реклама: Агентство Добрых Дел (dobroe.agency)
// Лицензия MIT. https://github.com/kolosovtem/vk-music-mac

import AppKit
import SwiftUI
import WebKit
import MediaPlayer
import Combine
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Константы

let kAppName   = "Музыка VK для Mac"
let kMusicURL  = URL(string: "https://vk.com/audio")!
let kAdURL     = URL(string: "https://dobroe.agency/")!
let kThanksURL = URL(string: "https://t.me/dobroeagency")!
let kDevURL    = URL(string: "https://produmano.kg/")!
let kRepoURL   = URL(string: "https://github.com/kolosovtem/vk-music-mac")!

enum PlayerCommand: String { case toggle, next, prev, like }

// MARK: - Перехват на старте страницы
// Запоминаем обработчики navigator.mediaSession, которые ставит сам VK (по ним работают медиаклавиши
// в браузере), его позицию трека и аудио-элемент плеера. Это меньше всего зависит от вёрстки сайта.

let mediaHookJS = #"""
(function(){
  if (window.__vkHook) return; window.__vkHook = true;
  window.__vkHandlers = {};
  try {
    var p = HTMLMediaElement.prototype.play;
    HTMLMediaElement.prototype.play = function(){ try { window.__vkMedia = this; } catch(e) {} return p.apply(this, arguments); };
  } catch(e) {}
  try {
    var ms = navigator.mediaSession;
    if (ms) {
      var sah = ms.setActionHandler.bind(ms);
      ms.setActionHandler = function(action, fn){ try { window.__vkHandlers[action] = fn; } catch(e) {} return sah(action, fn); };
      if (ms.setPositionState) {
        var sps = ms.setPositionState.bind(ms);
        ms.setPositionState = function(st){
          try { if (st) window.__vkPos = { d: +st.duration || 0, p: +st.position || 0, r: (st.playbackRate === undefined ? 1 : +st.playbackRate), t: Date.now() }; } catch(e) {}
          return sps(st);
        };
      }
    }
  } catch(e) {}
})();
"""#

// MARK: - JS-мост к веб-плееру VK
// Команды: обработчики mediaSession -> объект плеера VK (ap / getAudioPlayer) -> кнопки плеера -> клавиатура.
// Состояние: аудио-элемент + mediaSession + объект плеера + текст в шапке.

let bridgeJS = #"""
(function(){
  if (window.__vkV === 1) return; window.__vkV = 1;
  function norm(s){ return (s || '').replace(/\s+/g, ' ').trim(); }
  function decode(s){ var t = document.createElement('textarea'); t.innerHTML = s || ''; return norm(t.value); }
  function ap(){
    try {
      if (window.ap && typeof window.ap.isPlaying === 'function') return window.ap;
      if (typeof window.getAudioPlayer === 'function') { var p = window.getAudioPlayer(); if (p && typeof p.isPlaying === 'function') return p; }
    } catch(e) {}
    return null;
  }
  function h(name){ var hs = window.__vkHandlers || {}; return typeof hs[name] === 'function' ? hs[name] : null; }
  function call(name, extra){
    var f = h(name); if (!f) return false;
    var d = { action: name }; if (extra) for (var k in extra) d[k] = extra[k];
    try { f(d); return true; } catch(e) { return false; }
  }
  function root(){
    return document.querySelector('.top_audio_player') ||
           document.querySelector('[class*="AudioPlayer"]') ||
           document.querySelector('[class*="audio_page_player"]') ||
           document.querySelector('[data-testid*="audio_player" i]') ||
           document.querySelector('[data-testid*="player" i]') || null;
  }
  function first(list){
    for (var i = 0; i < list.length; i++) { var e = document.querySelector(list[i]); if (e) return e; }
    return null;
  }
  function byLabel(rx){
    var r = root(); if (!r) return null;
    var els = r.querySelectorAll('button,[role="button"],a,div[aria-label]');
    for (var i = 0; i < els.length; i++) {
      var l = norm(els[i].getAttribute('aria-label') || els[i].getAttribute('title')).toLowerCase();
      if (l && rx.test(l)) return els[i];
    }
    return null;
  }
  function media(){
    var m = window.__vkMedia;
    if (m && m.duration > 0 && isFinite(m.duration)) return m;
    var els = document.querySelectorAll('audio,video');
    for (var i = 0; i < els.length; i++) { if (els[i].duration > 0 && isFinite(els[i].duration)) return els[i]; }
    return null;
  }
  function current(){
    var p = ap(); if (!p) return null;
    try { var a = (typeof p.getCurrentAudio === 'function') ? p.getCurrentAudio() : p._currentAudio; return Array.isArray(a) ? a : null; } catch(e) { return null; }
  }
  function isPlaying(){
    var m = media(); if (m) return !m.paused;
    var p = ap(); if (p) { try { return !!p.isPlaying(); } catch(e) {} }
    var ms = navigator.mediaSession;
    return !!(ms && ms.playbackState === 'playing');
  }
  function key(k, code){
    var o = { key: k, code: code, bubbles: true, cancelable: true };
    var t = document.body || document.documentElement;
    t.dispatchEvent(new KeyboardEvent('keydown', o));
    t.dispatchEvent(new KeyboardEvent('keyup', o));
  }
  window.__vkCmd = function(c){
    var playing = isPlaying(), p = ap(), b = null;
    if (c === 'toggle') {
      if (call(playing ? 'pause' : 'play')) return 'session';
      if (p) { try { playing ? p.pause() : p.play(); return 'ap'; } catch(e) {} }
      var m = media(); if (m) { try { playing ? m.pause() : m.play(); return 'media'; } catch(e) {} }
      b = first(['.top_audio_player_play', '.audio_page_player_play']) ||
          byLabel(/^(пауза|воспроизвести|играть|слушать|продолжить|pause|play|resume)$/);
    } else if (c === 'next') {
      if (call('nexttrack')) return 'session';
      if (p && typeof p.playNext === 'function') { try { p.playNext(); return 'ap'; } catch(e) {} }
      b = first(['.top_audio_player_next', '.audio_page_player_next']) || byLabel(/(следующ|next)/);
    } else if (c === 'prev') {
      if (call('previoustrack')) return 'session';
      if (p && typeof p.playPrev === 'function') { try { p.playPrev(); return 'ap'; } catch(e) {} }
      b = first(['.top_audio_player_prev', '.audio_page_player_prev']) || byLabel(/(предыдущ|previous|prev)/);
    } else if (c === 'like') {
      b = first(['.audio_page_player_add', '.top_audio_player_add']) ||
          byLabel(/(добавить|в мою музыку|в коллекци|нравится|like|add to)/);
    }
    if (b) { b.click(); return 'button'; }
    if (c === 'toggle') { key(' ', 'Space'); return 'key'; }
    return 'none';
  };
  window.__vkSeek = function(t){
    if (call('seekto', { seekTime: t, fastSeek: false })) return 'session';
    var m = media(); if (m) { m.currentTime = t; return 'media'; }
    var p = ap(), a = current();
    if (p && a && typeof p.seek === 'function' && +a[5] > 0) { try { p.seek(t / +a[5]); return 'ap'; } catch(e) {} }
    return 'none';
  };
  window.__vkState = function(){
    var s = { title: '', artist: '', cover: '', playing: false, liked: false, likeKnown: false, position: 0, duration: 0, bar: !!root() };
    var ms = navigator.mediaSession;
    try {
      if (ms && ms.metadata) {
        s.title = norm(ms.metadata.title); s.artist = norm(ms.metadata.artist);
        var aw = ms.metadata.artwork || [];
        if (aw.length) s.cover = aw[aw.length - 1].src || '';
      }
    } catch(e) {}
    var a = current();
    if (a) {
      if (!s.title) s.title = decode(a[3]);
      if (!s.artist) s.artist = decode(a[4]);
      if (!s.cover && typeof a[14] === 'string' && a[14]) { var cv = a[14].split(','); s.cover = cv[cv.length - 1]; }
    }
    if (!s.title) {
      var t = first(['.top_audio_player_title', '.audio_page_player_title']);
      if (t) {
        var txt = norm(t.innerText), i = txt.search(/ [–—-] /);
        if (i > 0) { s.artist = txt.slice(0, i); s.title = txt.slice(i + 3); } else s.title = txt;
      }
    }
    s.playing = isPlaying();
    var m = media();
    if (m) { s.position = m.currentTime; s.duration = m.duration; }
    if (!s.duration && window.__vkPos && window.__vkPos.d > 0) {
      var q = window.__vkPos; s.duration = q.d;
      s.position = Math.min(q.d, q.p + (s.playing ? (Date.now() - q.t) / 1000 * (q.r || 1) : 0));
    }
    if (!s.duration && a && +a[5] > 0) {
      s.duration = +a[5];
      var p = ap(); try { if (p && typeof p.getCurrentProgress === 'function') s.position = p.getCurrentProgress() * s.duration; } catch(e) {}
    }
    var lb = byLabel(/(добавить|в мою музыку|в коллекци|нравится|like)/);
    if (lb) { var pr = lb.getAttribute('aria-pressed'); if (pr !== null) { s.liked = (pr === 'true'); s.likeKnown = true; } }
    return s;
  };
})();
"""#

// MARK: - Скрытие рекламы
// Только прячем рекламные блоки на странице. Сетевые запросы не трогаем: аудиореклама внутри
// плеера VK завязана на них, и блокировка может сломать воспроизведение.

let adBlockJS = #"""
(function(){
  if (window.__vkAdBlock) return; window.__vkAdBlock = true;
  var css = '#ads_left,.ads_left,[id^="ads_left"],.ads_ad_box,[class*="ads_ad_"],[data-ad-view],' +
            '[data-ad-block-uid],[class*="AdsBlock"],[class*="AdBanner"],[class*="adBanner"],' +
            '[data-vkm-ad="1"]{display:none!important}';
  function addStyle(){
    if (document.getElementById('vkm-adblock-css')) return;
    var s = document.createElement('style'); s.id = 'vkm-adblock-css'; s.textContent = css;
    (document.head || document.documentElement).appendChild(s);
  }
  function safe(el){
    return !el.closest('.top_audio_player,[class*="AudioPlayer"],[class*="audio_page_player"],[class*="audio_row"],[class*="AudioRow"],nav,header,#side_bar');
  }
  function hideCard(el){
    if (!el || !safe(el)) return;
    var card = el, n = el.parentElement;
    for (var i = 0; i < 10 && n && n !== document.body && n !== document.documentElement; i++) {
      if (n.getBoundingClientRect().width > 560) break;
      card = n; n = n.parentElement;
    }
    card.setAttribute('data-vkm-ad', '1');
  }
  var LABEL = /^(реклама|рекламная запись|ad|ads|advertisement|sponsored)$/i;
  function scan(){
    addStyle();
    document.querySelectorAll('a[href*="ad.mail.ru"],a[href*="ads.vk.com"],a[href*="/away.php?to=https%3A%2F%2Fad."]').forEach(hideCard);
    var els = document.querySelectorAll('span,div,p,small,a,sup');
    for (var i = 0; i < els.length; i++) {
      var e = els[i];
      if (e.childElementCount === 0) {
        var t = (e.textContent || '').trim();
        if (t.length <= 20 && LABEL.test(t)) hideCard(e);
      }
    }
  }
  var pending = false;
  function schedule(){
    if (pending) return; pending = true;
    setTimeout(function(){ pending = false; try { scan(); } catch(e) {} }, 700);
  }
  new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true });
  schedule();
})();
"""#

// MARK: - Модель

final class PlayerModel: ObservableObject {
    @Published var title = ""
    @Published var artist = ""
    @Published var coverURL: URL?
    @Published var cover: NSImage?
    @Published var isPlaying = false
    @Published var liked = false
    @Published var likeKnown = false
    @Published var position: Double = 0
    @Published var duration: Double = 0
    var hasTrack: Bool { !title.isEmpty }
}

// MARK: - Глобальные горячие клавиши (Carbon)

final class HotKeys {
    static let shared = HotKeys()
    private var actions: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private var handlerInstalled = false

    func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { HotKeys.shared.fire(id) }
            return noErr
        }, 1, &spec, nil, nil)
    }

    func fire(_ id: UInt32) { actions[id]?() }

    func register(id: UInt32, keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        installHandler()
        actions[id] = action
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x564B4D55), id: id) // 'VKMU'
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hkID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref { refs.append(ref) }
    }

    func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        actions.removeAll()
    }
}

// MARK: - Строка перемотки

struct SeekBar: View {
    @ObservedObject var model: PlayerModel
    let seek: (Double) -> Void
    @State private var dragValue: Double? = nil

    var body: some View {
        VStack(spacing: 2) {
            Slider(value: Binding(get: { min(dragValue ?? model.position, max(model.duration, 1)) },
                                  set: { dragValue = $0 }),
                   in: 0...max(model.duration, 1),
                   onEditingChanged: { editing in
                       if !editing, let v = dragValue {
                           seek(v)
                           model.position = v
                           dragValue = nil
                       }
                   })
                .controlSize(.small)
            HStack {
                Text(fmt(dragValue ?? model.position))
                Spacer()
                Text(fmt(model.duration))
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundColor(.secondary)
        }
    }

    func fmt(_ t: Double) -> String {
        guard t.isFinite, t >= 0 else { return "0:00" }
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Мини-плеер (поповер)

struct PopoverView: View {
    @ObservedObject var model: PlayerModel
    let action: (PlayerCommand) -> Void
    let openPlayer: () -> Void
    let seek: (Double) -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15))
                    if let img = model.cover {
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "music.note").font(.system(size: 26)).foregroundColor(.secondary)
                    }
                }
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 3) {
                    if model.hasTrack {
                        Text(model.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                        Text(model.artist).font(.system(size: 12)).foregroundColor(.secondary).lineLimit(1)
                    } else {
                        Text("Ничего не играет").font(.system(size: 13, weight: .semibold))
                        Text("Откройте плеер, войдите в VK и включите музыку")
                            .font(.system(size: 11)).foregroundColor(.secondary).lineLimit(3)
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 26) {
                iconButton("backward.fill", size: 18) { action(.prev) }
                iconButton(model.isPlaying ? "pause.circle.fill" : "play.circle.fill", size: 38) { action(.toggle) }
                iconButton("forward.fill", size: 18) { action(.next) }
                iconButton(model.likeKnown && model.liked ? "checkmark.circle.fill" : "plus.circle", size: 18,
                           tint: model.likeKnown && model.liked ? .accentColor : .primary) { action(.like) }
                    .help("Добавить в мою музыку")
                iconButton("macwindow", size: 16, openPlayer)
                    .help("Открыть VK Музыку")
            }
            .frame(maxWidth: .infinity)

            if model.duration > 0 {
                SeekBar(model: model, seek: seek)
            }

            Divider()

            VStack(spacing: 6) {
                Link(destination: kAdURL) {
                    Text("Реклама: Агентство Добрых Дел - маркетинг под ключ")
                        .font(.system(size: 11, weight: .medium))
                }
                HStack {
                    Link("Сказать спасибо", destination: kThanksURL).font(.system(size: 10))
                    Spacer()
                    Link("Разработано produmano.kg", destination: kDevURL).font(.system(size: 10))
                }
            }
        }
        .padding(14)
        .frame(width: 310)
    }

    @ViewBuilder
    func iconButton(_ name: String, size: CGFloat, tint: Color = .primary, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: name).font(.system(size: size)).foregroundColor(tint)
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
    }
}

// MARK: - Приложение

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, NSPopoverDelegate {
    let model = PlayerModel()
    var statusItem: NSStatusItem!
    let popover = NSPopover()
    var window: NSWindow!
    var webView: WKWebView!
    var timer: Timer?
    var remoteOn = false
    var lastCommand: (PlayerCommand, Date)?
    var loadingCover: URL?

    let defaults = UserDefaults.standard

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["showTitle": true, "mediaKeys": true, "hotkeys": true, "hideAds": true, "titleLength": 32])
        setupMainMenu()
        setupWeb()
        setupStatusItem()
        setupPopover()
        if defaults.bool(forKey: "mediaKeys") { setupRemote() }
        if defaults.bool(forKey: "hotkeys") { setupHotkeys() }

        setPollInterval(1.5)

        if !defaults.bool(forKey: "launchedBefore") {
            defaults.set(true, forKey: "launchedBefore")
            showWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(); return true
    }

    // MARK: Веб-плеер

    func setupWeb() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.applicationNameForUserAgent = "Version/18.1 Safari/605.1.15"
        cfg.preferences.setValue(true, forKey: "developerExtrasEnabled")

        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1180, height: 780), configuration: cfg)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true

        // Чтобы скрытое окно не «засыпало» и музыка с таймерами работали в фоне.
        let sel = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if let m = class_getInstanceMethod(WKWebView.self, sel) {
            typealias SetBool = @convention(c) (AnyObject, Selector, Bool) -> Void
            unsafeBitCast(method_getImplementation(m), to: SetBool.self)(webView, sel, false)
        }

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = kAppName
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = webView
        window.minSize = NSSize(width: 800, height: 560)
        window.center()
        window.setFrameAutosaveName("VKMMainWindow")

        applyAdBlock { [weak self] in self?.webView.load(URLRequest(url: kMusicURL)) }
    }

    func applyAdBlock(then done: (() -> Void)? = nil) {
        let ucc = webView.configuration.userContentController
        ucc.removeAllUserScripts()
        ucc.addUserScript(WKUserScript(source: mediaHookJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        if defaults.bool(forKey: "hideAds") {
            ucc.addUserScript(WKUserScript(source: adBlockJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        done?()
    }

    @objc func toggleHideAds() {
        defaults.set(!defaults.bool(forKey: "hideAds"), forKey: "hideAds")
        applyAdBlock { [weak self] in self?.webView.reload() }
    }

    // Окна входа (VK ID и др.) открываем отдельным маленьким окном внутри приложения,
    // чтобы вход через всплывающее окно работал. Чужие ссылки уходят в обычный браузер.
    var popups: [NSWindow] = []

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard navigationAction.targetFrame == nil else { return nil }
        let url = navigationAction.request.url
        if let url, url.scheme?.hasPrefix("http") == true, !isVK(url) {
            NSWorkspace.shared.open(url)
            return nil
        }
        let pv = WKWebView(frame: NSRect(x: 0, y: 0, width: 560, height: 700), configuration: configuration)
        pv.uiDelegate = self
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 700),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Вход - \(kAppName)"
        w.isReleasedWhenClosed = false
        w.contentView = pv
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        popups.append(w)
        return pv
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let w = popups.first(where: { $0.contentView === webView }) {
            w.orderOut(nil)
            popups.removeAll { $0 === w }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if webView === self.webView, navigationAction.navigationType == .linkActivated,
           navigationAction.targetFrame?.isMainFrame == true,
           let url = navigationAction.request.url, url.scheme?.hasPrefix("http") == true, !isVK(url) {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // Домены VK и сервисов входа, которые открываются внутри приложения
    func isVK(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return true }
        return ["vk.com", "vk.ru", "vk.me", "vk.cc", "vkontakte.ru", "userapi.com", "vk-cdn.net", "vkuser.net",
                "mycdn.me", "ok.ru", "mail.ru", "vk.company"]
            .contains { host == $0 || host.hasSuffix("." + $0) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.poll() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    func showWindow() {
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func hideWindow() {
        window.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hideWindow()   // закрытие окна только прячет его, музыка продолжает играть
        return false
    }

    // MARK: Опрос состояния и команды

    func setPollInterval(_ seconds: TimeInterval) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { [weak self] _ in self?.poll() }
    }

    func popoverDidClose(_ notification: Notification) { setPollInterval(1.5) }

    func seekTo(_ seconds: Double) {
        webView.evaluateJavaScript(bridgeJS + "\n;window.__vkSeek(\(seconds))") { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.poll() }
        }
    }

    func poll() {
        webView.evaluateJavaScript(bridgeJS + "\n;window.__vkState()") { [weak self] result, _ in
            guard let self, let d = result as? [String: Any] else { return }
            self.apply(d)
        }
    }

    func apply(_ d: [String: Any]) {
        let title = (d["title"] as? String) ?? ""
        let artist = (d["artist"] as? String) ?? ""
        let playing = (d["playing"] as? Bool) ?? false
        let liked = (d["liked"] as? Bool) ?? false
        let likeKnown = (d["likeKnown"] as? Bool) ?? false
        let cover = URL(string: (d["cover"] as? String) ?? "")
        let position = (d["position"] as? Double) ?? 0
        let duration = (d["duration"] as? Double) ?? 0
        if abs(model.position - position) > 0.2 { model.position = position }
        if abs(model.duration - duration) > 0.5 { model.duration = duration; updateNowPlaying() }

        var changed = false
        if model.title != title { model.title = title; changed = true }
        if model.artist != artist { model.artist = artist; changed = true }
        if model.isPlaying != playing { model.isPlaying = playing; changed = true }
        if model.liked != liked { model.liked = liked }
        if model.likeKnown != likeKnown { model.likeKnown = likeKnown }
        if model.coverURL != cover {
            model.coverURL = cover
            model.cover = nil
            loadCover(cover)
            changed = true
        }
        if changed {
            updateStatusTitle()
            updateNowPlaying()
        }
    }

    func loadCover(_ url: URL?) {
        guard let url else { return }
        loadingCover = url
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let img = NSImage(data: data) else { return }
            DispatchQueue.main.async {
                guard let self, self.loadingCover == url else { return }
                self.model.cover = img
                self.updateNowPlaying()
            }
        }.resume()
    }

    func send(_ cmd: PlayerCommand) {
        // защита от двойного срабатывания (например, медиаклавиша + WebKit)
        if let lc = lastCommand, lc.0 == cmd, Date().timeIntervalSince(lc.1) < 0.35 { return }
        lastCommand = (cmd, Date())
        webView.evaluateJavaScript(bridgeJS + "\n;window.__vkCmd('\(cmd.rawValue)')") { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.poll() }
        }
    }

    // MARK: Строка меню

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = statusItem.button {
            let img = NSImage(systemSymbolName: "music.note", accessibilityDescription: kAppName)
            img?.isTemplate = true
            b.image = img
            b.imagePosition = .imageLeading
            b.target = self
            b.action = #selector(statusClicked(_:))
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateStatusTitle()
    }

    func updateStatusTitle() {
        guard let b = statusItem?.button else { return }
        var text = ""
        if defaults.bool(forKey: "showTitle") && model.hasTrack {
            text = model.artist.isEmpty ? model.title : "\(model.artist) - \(model.title)"
            let maxLen = max(10, defaults.integer(forKey: "titleLength"))
            if text.count > maxLen { text = String(text.prefix(maxLen - 1)) + "…" }
            text = " " + text
        }
        b.title = text
        b.appearsDisabled = model.hasTrack && !model.isPlaying
        b.toolTip = model.hasTrack ? "\(model.artist) - \(model.title)" : kAppName
    }

    @objc func statusClicked(_ sender: NSStatusBarButton) {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true {
            popover.performClose(nil)
            statusItem.menu = buildMenu()
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            togglePopover()
        }
    }

    func setupPopover() {
        let view = PopoverView(model: model,
                               action: { [weak self] cmd in self?.send(cmd) },
                               openPlayer: { [weak self] in self?.popover.performClose(nil); self?.showWindow() },
                               seek: { [weak self] t in self?.seekTo(t) })
        let host = NSHostingController(rootView: view)
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.delegate = self
        popover.animates = true
    }

    func togglePopover() {
        guard let b = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            poll()
            setPollInterval(0.5)
            popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func buildMenu() -> NSMenu {
        let m = NSMenu()
        if model.hasTrack {
            let now = NSMenuItem(title: "\(model.artist) - \(model.title)", action: nil, keyEquivalent: "")
            now.isEnabled = false
            m.addItem(now)
            m.addItem(.separator())
        }
        m.addItem(item(model.isPlaying ? "Пауза" : "Играть", #selector(menuToggle)))
        m.addItem(item("Следующий трек", #selector(menuNext)))
        m.addItem(item("Предыдущий трек", #selector(menuPrev)))
        m.addItem(item("Добавить в мою музыку", #selector(menuLike)))
        m.addItem(.separator())
        m.addItem(item("Открыть VK Музыку", #selector(menuOpen)))
        m.addItem(item("Обновить страницу", #selector(menuReload)))
        m.addItem(.separator())

        let settings = NSMenu()
        settings.addItem(check("Скрывать рекламу на сайте", #selector(toggleHideAds), defaults.bool(forKey: "hideAds")))
        settings.addItem(check("Название трека в строке меню", #selector(toggleShowTitle), defaults.bool(forKey: "showTitle")))
        settings.addItem(check("Медиаклавиши (F7 F8 F9)", #selector(toggleMediaKeys), defaults.bool(forKey: "mediaKeys")))
        settings.addItem(check("Горячие клавиши ⌃⌥", #selector(toggleHotkeys), defaults.bool(forKey: "hotkeys")))
        settings.addItem(check("Запускать при входе в систему", #selector(toggleLogin), SMAppService.mainApp.status == .enabled))
        settings.addItem(.separator())
        settings.addItem(item("Выйти из аккаунта VK…", #selector(resetLogin)))
        let sItem = NSMenuItem(title: "Настройки", action: nil, keyEquivalent: "")
        sItem.submenu = settings
        m.addItem(sItem)

        m.addItem(.separator())
        m.addItem(item("Реклама: Агентство Добрых Дел", #selector(openAd)))
        m.addItem(item("Сказать спасибо", #selector(openThanks)))
        m.addItem(item("Разработано produmano.kg", #selector(openDev)))
        m.addItem(item("Проект на GitHub", #selector(openRepo)))
        m.addItem(.separator())
        let q = NSMenuItem(title: "Выход", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        m.addItem(q)
        return m
    }

    func item(_ title: String, _ sel: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        i.target = self
        return i
    }

    func check(_ title: String, _ sel: Selector, _ on: Bool) -> NSMenuItem {
        let i = item(title, sel)
        i.state = on ? .on : .off
        return i
    }

    @objc func menuToggle() { send(.toggle) }
    @objc func menuNext() { send(.next) }
    @objc func menuPrev() { send(.prev) }
    @objc func menuLike() { send(.like) }
    @objc func menuOpen() { showWindow() }
    @objc func menuReload() { webView.reload() }
    @objc func openAd() { NSWorkspace.shared.open(kAdURL) }
    @objc func openThanks() { NSWorkspace.shared.open(kThanksURL) }
    @objc func openDev() { NSWorkspace.shared.open(kDevURL) }
    @objc func openRepo() { NSWorkspace.shared.open(kRepoURL) }

    @objc func toggleShowTitle() {
        defaults.set(!defaults.bool(forKey: "showTitle"), forKey: "showTitle")
        updateStatusTitle()
    }

    @objc func toggleMediaKeys() {
        let on = !defaults.bool(forKey: "mediaKeys")
        defaults.set(on, forKey: "mediaKeys")
        on ? setupRemote() : teardownRemote()
    }

    @objc func toggleHotkeys() {
        let on = !defaults.bool(forKey: "hotkeys")
        defaults.set(on, forKey: "hotkeys")
        on ? setupHotkeys() : HotKeys.shared.unregisterAll()
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            alert("Не получилось изменить автозапуск",
                  "Переместите приложение в папку «Программы» и попробуйте ещё раз.\n\n\(error.localizedDescription)")
        }
    }

    @objc func resetLogin() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Выйти из аккаунта VK?"
        a.informativeText = "Будут удалены cookies и данные сайта внутри приложения. Потом нужно будет войти заново."
        a.addButton(withTitle: "Выйти")
        a.addButton(withTitle: "Отмена")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let store = WKWebsiteDataStore.default()
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { [weak self] in
            self?.webView.load(URLRequest(url: kMusicURL))
            self?.showWindow()
        }
    }

    func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    // MARK: Медиаклавиши и «Сейчас играет»

    func setupRemote() {
        guard !remoteOn else { return }
        remoteOn = true
        let c = MPRemoteCommandCenter.shared()
        c.togglePlayPauseCommand.isEnabled = true
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.send(.toggle); return .success }
        c.playCommand.isEnabled = true
        c.playCommand.addTarget { [weak self] _ in
            if self?.model.isPlaying == false { self?.send(.toggle) }
            return .success
        }
        c.pauseCommand.isEnabled = true
        c.pauseCommand.addTarget { [weak self] _ in
            if self?.model.isPlaying == true { self?.send(.toggle) }
            return .success
        }
        c.nextTrackCommand.isEnabled = true
        c.nextTrackCommand.addTarget { [weak self] _ in self?.send(.next); return .success }
        c.previousTrackCommand.isEnabled = true
        c.previousTrackCommand.addTarget { [weak self] _ in self?.send(.prev); return .success }
        updateNowPlaying()
    }

    func teardownRemote() {
        remoteOn = false
        let c = MPRemoteCommandCenter.shared()
        [c.togglePlayPauseCommand, c.playCommand, c.pauseCommand, c.nextTrackCommand, c.previousTrackCommand]
            .forEach { $0.removeTarget(nil) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    func updateNowPlaying() {
        guard remoteOn else { return }
        let center = MPNowPlayingInfoCenter.default()
        guard model.hasTrack else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: model.title,
            MPMediaItemPropertyArtist: model.artist,
            MPNowPlayingInfoPropertyPlaybackRate: model.isPlaying ? 1.0 : 0.0
        ]
        if model.duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = model.duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = model.position
        }
        if let img = model.cover {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        }
        center.nowPlayingInfo = info
        center.playbackState = model.isPlaying ? .playing : .paused
    }

    // MARK: Горячие клавиши

    func setupHotkeys() {
        HotKeys.shared.unregisterAll()
        let mods = controlKey | optionKey
        HotKeys.shared.register(id: 1, keyCode: kVK_Space, modifiers: mods) { [weak self] in self?.send(.toggle) }
        HotKeys.shared.register(id: 2, keyCode: kVK_RightArrow, modifiers: mods) { [weak self] in self?.send(.next) }
        HotKeys.shared.register(id: 3, keyCode: kVK_LeftArrow, modifiers: mods) { [weak self] in self?.send(.prev) }
        HotKeys.shared.register(id: 4, keyCode: kVK_ANSI_L, modifiers: mods) { [weak self] in self?.send(.like) }
    }

    // MARK: Главное меню (нужно для ⌘C / ⌘V при входе в аккаунт)

    func setupMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Скрыть окно", action: #selector(hideWindowAction), keyEquivalent: "w").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Выйти из \(kAppName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Правка")
        edit.addItem(withTitle: "Отменить", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Повторить", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Вырезать", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Копировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Выбрать все", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let viewItem = NSMenuItem()
        let view = NSMenu(title: "Вид")
        view.addItem(withTitle: "Обновить", action: #selector(menuReload), keyEquivalent: "r").target = self
        view.addItem(withTitle: "Назад", action: #selector(goBack), keyEquivalent: "[").target = self
        view.addItem(withTitle: "Вперёд", action: #selector(goForward), keyEquivalent: "]").target = self
        viewItem.submenu = view
        main.addItem(viewItem)

        NSApp.mainMenu = main
    }

    @objc func hideWindowAction() { hideWindow() }
    @objc func goBack() { webView.goBack() }
    @objc func goForward() { webView.goForward() }
}

// MARK: - Точка входа

@main
struct VKMusicMacApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
