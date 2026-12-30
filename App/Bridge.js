// Injected at document-start into the SmartCarEV web app on iOS.
// Provides window.AppBridge (parity with the Android JS interface) and routes the
// W3C Geolocation API to the native CoreLocation bridge (phone GPS first).
(function () {
  if (window.__scevReady) return;
  window.__scevReady = true;

  function post(m) {
    try { window.webkit.messageHandlers.scev.postMessage(m); } catch (e) {}
  }

  // ---- AppBridge: same surface the web app already calls on Android ----
  window.SCEV_PLATFORM = "ios";
  window.AppBridge = {
    _v: "__APP_VERSION__",
    version: function () { return this._v; },
    platform: function () { return "ios"; },
    requestLocationPermission: function () { post({ type: "locPerm" }); },
    // App Store delivers updates on iOS — no in-app APK download.
    downloadUpdate: function () {}
  };

  // ---- Native geolocation bridge ----
  var cbs = {};   // id -> { success, error, watch }
  var seq = 1;

  window.__scevGeo = {
    push: function (id, data) {
      var c = cbs[id];
      if (!c) return;
      var pos;
      try { pos = JSON.parse(data); } catch (e) { return; }
      try { c.success(pos); } catch (e) {}
      if (!c.watch) delete cbs[id];
    },
    fail: function (id, code, msg) {
      var c = cbs[id];
      if (!c) return;
      if (c.error) {
        try {
          c.error({ code: code, message: msg, PERMISSION_DENIED: 1, POSITION_UNAVAILABLE: 2, TIMEOUT: 3 });
        } catch (e) {}
      }
      if (!c.watch) delete cbs[id];
    }
  };

  var nativeGeo = {
    getCurrentPosition: function (success, error, options) {
      var id = seq++;
      cbs[id] = { success: success, error: error, watch: false, options: options || {} };
      post({ type: "geoCurrent", id: id });
    },
    watchPosition: function (success, error, options) {
      var id = seq++;
      cbs[id] = { success: success, error: error, watch: true, options: options || {} };
      post({ type: "geoWatch", id: id });
      return id;
    },
    clearWatch: function (id) {
      if (cbs[id]) delete cbs[id];
      post({ type: "geoClear", id: id });
    }
  };

  try {
    Object.defineProperty(navigator, "geolocation", { value: nativeGeo, configurable: true });
  } catch (e) {
    try { navigator.geolocation = nativeGeo; } catch (e2) {}
  }
})();
