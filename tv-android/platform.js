// SPDX-License-Identifier: AGPL-3.0-only
// Android TV'ye özgü işler; asıl iş MainActivity.java ve OverlayService.java'dadır. webOS karşılığı: tv-webos/platform.js
(function () {
  'use strict';

  var bridge = window.AndroidTV;
  var hdmiStatus = function () {};
  var relaunch = function () {};
  // Katman modu: sayfa TV'nin kendi HDMI ekranının üstündeki, kumandanın ulaşmadığı şeffaf pencerede çalışır.
  var overlay = !!(bridge.isOverlay && bridge.isOverlay());
  // Açık altyazı bağlantıları (tarama sırasında birden çok EventSource olabilir); sayısı 0'a inince bağlantı koptu sayılır.
  var openSources = 0;
  var reportedOpen = null;

  // Uygulamadan çıkılınca (Ana ekran, başka uygulama) Türkçe dublaj susar, öne gelince yeniden duyulur. Ortak sayfa sesi
  // new Audio(...) ile çalar; burada sarılır ki çalan ve arka plandayken başlayan ses kısılsın. Zamanlama değişmez.
  var NativeAudio = window.Audio;
  var muted = false;
  var lastAudio = null;
  if (NativeAudio) {
    var TrackedAudio = function (url) {
      var audio = url === undefined ? new NativeAudio() : new NativeAudio(url);
      audio.muted = muted;
      lastAudio = audio;
      return audio;
    };
    TrackedAudio.prototype = NativeAudio.prototype;
    window.Audio = TrackedAudio;
  }
  // Uygulama içi modda ekran arka plana düşünce (TV kendi HDMI oynatıcısını öne çekti: TCL Google TV'de PS5 60 Hz'e
  // geçince; Ana ekran) altyazı bağlantısı bırakılır, öne gelince yeniden kurulur (Samsung'daki closeWhenHidden). Eskiden
  // bağlantı arka planda açık kalıyordu: telefon/bilgisayar "TV bağlı" görüyor, deneme yazısı bile görünmeyen sayfaya
  // gidiyordu; Android'in arka plan uygulamalarını dondurması da bağlantıyı yarı açık bırakıyordu. Bağlantı düşünce
  // telefon/bilgisayar "CouchSubs'ı TV'de açın" der. Katman penceresi hep görünür: orada bırakılmaz.
  window.__onBackground = function (hidden) {
    muted = !!hidden;
    if (lastAudio) lastAudio.muted = muted;
    if (!overlay && window.__pageHidden) window.__pageHidden(!!hidden);
  };

  window.__onHdmiStatus = function (kind) { hdmiStatus(kind); };
  window.__onRelaunch = function (raw) { relaunch(raw); };
  // Kumanda tuşunu sayfaya iletir (Geri ve renk tuşları sayfaya kendiliğinden gelmez).
  window.__onKey = function (code) {
    var event = new Event('keydown', { cancelable: true });
    event.keyCode = code;
    document.dispatchEvent(event);
  };

  // Bağlantı durumu Android'e bildirilir: katman uzun süre bağlantısız kalırsa kendini kapatır (OverlayIdle.java).
  // Katmanda ekrana hiçbir durum işareti çizilmez. beta.104'e kadar bağlantı 5 sn kopuk kalınca sağ üstte küçük pembe bir
  // nokta çıkıyordu; bilgisayar kapanınca katman da açık kaldığından nokta TV yeniden başlatılana kadar duruyordu (Vestel).
  function connection() {
    var open = openSources > 0;
    if (!overlay || open === reportedOpen) return;
    reportedOpen = open;
    try { if (bridge.connection) bridge.connection(open); } catch (e) { /* eski köprü */ }
  }

  function setupOverlay() {
    var style = document.createElement('style');
    // Bekleme kutusu ve demo kumandayla kapatılamaz; oyunun üstünde asılı kalmasın.
    style.textContent = 'body.overlay #waiting, body.overlay #demo-badge { display: none !important; }';
    document.head.appendChild(style);
    document.body.className += ' overlay';
    connection();
  }

  // Ortak sayfanın EventSource'u sarılır: bilgisayarın görüntü modu seçimi (style olayındaki displayMode) Android'e
  // iletilir, bağlantı durumu katmana bildirilir. Sayfanın kendi dinleyicileri olduğu gibi çalışır.
  var NativeSource = window.EventSource;
  if (NativeSource) {
    var Source = function (url, options) {
      var source = options === undefined ? new NativeSource(url) : new NativeSource(url, options);
      var counted = false;
      var track = function (open) {
        if (open === counted) return;
        counted = open;
        openSources += open ? 1 : -1;
        connection();
      };
      source.addEventListener('open', function () { track(true); });
      source.addEventListener('error', function () { track(source.readyState === 1); });
      var close = source.close;
      source.close = function () {
        track(false);
        return close.apply(source, arguments);
      };
      source.addEventListener('style', function (e) {
        var mode;
        try { mode = JSON.parse(e.data).displayMode; } catch (err) { return; }
        if (typeof mode === 'string' && bridge.setDisplayMode) bridge.setDisplayMode(mode);
      });
      return source;
    };
    Source.prototype = NativeSource.prototype;
    Source.CONNECTING = 0;
    Source.OPEN = 1;
    Source.CLOSED = 2;
    window.EventSource = Source;
  }

  window.COUCHSUBS_PLATFORM = {
    backKey: 4,

    // Uygulamanın kurulduğu mağaza: Google Play'den kurulduysa 'play' (TvPage.installSource). Ortak sayfa bunu altyazı akışında
    // bildirir; eski Play kopyasında "TV uygulaması eski" notu "Play Store'dan güncelleyin" der (22 Ara). Eski uygulamada yok.
    appStore: (bridge.installSource && bridge.installSource()) || '',

    // Dublaj <audio> ile çalınır (LG ve Samsung'da Web Audio): HDMI'yi TvView gösterdiği için karışmaz, yukarıdaki
    // sarmalayıcı da sesi arka planda susturabilir.
    speechElement: true,

    // Uygulama içi modda arka plandayken bağlantı bırakılır (bkz. __onBackground); katmanda bırakılmaz.
    closeWhenHidden: !overlay,

    init: function () {
      // Android TV'nin güvenli alanı (yanlarda 48dp, üstte 27dp: 1080p'de 96 ve 54 piksel, TV-OV) artık ortak
      // style.css'in varsayılanıdır; burada ayrıca kurulmaz.
      if (overlay) setupOverlay();
      // Panelde Android uygulamasının kendi sürümü görünsün (ortak sayfadaki sayı LG ve Samsung'unkidir).
      var version = bridge.appVersion ? bridge.appVersion() : '';
      if (version) {
        window.addEventListener('load', function () {
          var el = document.getElementById('app-version');
          if (el) el.textContent = version;
        });
      }
    },

    launchParams: function () { return bridge.launchParams(); },

    onRelaunch: function (callback) { relaunch = callback; },

    // onStatus: 'loading' | 'ready' | 'playing' | 'inputError' | 'sourceError'
    showHdmi: function (port, host, onStatus) {
      hdmiStatus = onStatus;
      onStatus('loading');
      bridge.showHdmi(port);
    },

    // Yalnız "0" tuşundan sonra çağrılır (elle seçim bırakıldı): uygulamanın kaydettiği giriş de unutulur.
    findConsolePort: function (callback) {
      if (bridge.forgetInput) bridge.forgetInput();
      var port = bridge.consolePort();
      callback(port > 0 ? port : null, port > 0 ? 'HDMI ' + port : null);
    },

    // Açılışta açılacak giriş (#367): CEC'te PS5/Xbox adı, kayıtlı seçim, son görüntü gelen giriş, tek bağlı giriş.
    // Bulunamazsa port null: HDMI 1 açılmaz, chooseInput() giriş seçiciyi gösterir. auto: kendiliğinden bulundu.
    pickPort: !bridge.pickPort ? null : function (saved, callback) {
      var parts = String(bridge.pickPort(saved || 0)).split(':');
      var port = Number(parts[0]) || null;
      var reason = parts[1] || '';
      callback(port, reason === 'console' || reason === 'active');
    },

    chooseInput: function () { bridge.chooseInput(); },

    // Önek uzunluğu (localPrefix, 0.9.100'den önceki APK'da yok): app.js /24'ten büyük ağları da tarar (en çok /22).
    localAddress: function (callback) {
      var ip = bridge.localAddress() || null;
      var prefix = null;
      try { prefix = ip && bridge.localPrefix ? bridge.localPrefix() : null; } catch (e) { prefix = null; }
      callback(ip, prefix > 0 ? prefix : null);
    },

    // Bilgi panelindeki ikinci tanı satırı: görüntü modu (uygulama içinde / katman), TvView'in durumu, cihazın üreticisi,
    // modeli, Android ve WebView sürümü. Eski TV uygulamasının köprüsünde yoktur; o zaman yalnız WebView sürümü yazar.
    diagnostics: function () {
      var text = '';
      try { text = bridge.diagnostics ? String(bridge.diagnostics() || '') : ''; } catch (e) { text = ''; }
      var chrome = /Chrom(?:e|ium)\/([\d.]+)/.exec(window.navigator.userAgent || '');
      return (text ? text + ' · ' : '') + 'WebView ' + (chrome ? chrome[1] : '?');
    },

    // TV olay günlüğünün uygulama tarafı (MainActivity: HDMI girişinin açılması/bırakılması, ekranın kurulması/geri
    // alınması, kapanma isteği; bkz. TvEvents.java): bekleyen satırlar, app.js bilgisayara/telefona gönderir (0.9.116).
    takeEvents: function () {
      var raw = '';
      try { raw = bridge.takeEvents ? String(bridge.takeEvents() || '') : ''; } catch (e) { raw = ''; }
      return raw ? raw.split('\n') : [];
    },

    exit: function () { bridge.exit(); }
  };
})();
