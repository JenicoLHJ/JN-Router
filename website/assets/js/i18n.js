/* =====================================================================
   JN-Router website — i18n engine (12 locales, English default)
   Zero dependencies. Locale dictionaries live in assets/js/i18n/<code>.js
   and register themselves into JNI18N.dict. Every visible string on every
   page is driven by data-i18n* attributes, so switching a locale replaces
   the whole UI with no mixed-language remnants.
   ===================================================================== */
(function () {
  "use strict";

  var LOCALES = [
    { code: "en", name: "English", dir: "ltr" },
    { code: "zh-CN", name: "简体中文", dir: "ltr" },
    { code: "zh-TW", name: "繁體中文", dir: "ltr" },
    { code: "ja", name: "日本語", dir: "ltr" },
    { code: "ko", name: "한국어", dir: "ltr" },
    { code: "es", name: "Español", dir: "ltr" },
    { code: "fr", name: "Français", dir: "ltr" },
    { code: "de", name: "Deutsch", dir: "ltr" },
    { code: "pt", name: "Português", dir: "ltr" },
    { code: "ru", name: "Русский", dir: "ltr" },
    { code: "ar", name: "العربية", dir: "rtl" },
    { code: "it", name: "Italiano", dir: "ltr" }
  ];
  var DEFAULT_LOCALE = "en";
  var STORAGE_KEY = "jn_locale";
  var BASE_DIR = (function () {
    var s = document.querySelector('script[src*="i18n.js"]');
    if (s && s.src) { return s.src.replace(/i18n\.js.*$/, ""); }
    return "assets/js/";
  })();

  var dict = {};
  var current = DEFAULT_LOCALE;
  var loading = {};
  var localeHooks = [];

  /* ---------------- helpers ---------------- */

  function normalize(code) {
    if (!code) return null;
    var c = String(code).trim().toLowerCase();
    for (var i = 0; i < LOCALES.length; i++) {
      if (LOCALES[i].code.toLowerCase() === c) return LOCALES[i].code;
    }
    if (c.indexOf("zh") === 0) {
      if (c.indexOf("hant") !== -1 || c.indexOf("tw") !== -1 || c.indexOf("hk") !== -1 || c.indexOf("mo") !== -1) return "zh-TW";
      return "zh-CN";
    }
    var prefix = c.split("-")[0];
    for (var j = 0; j < LOCALES.length; j++) {
      if (LOCALES[j].code.split("-")[0] === prefix) return LOCALES[j].code;
    }
    return null;
  }

  function detect() {
    var candidates = [];
    try {
      var saved = window.localStorage.getItem(STORAGE_KEY);
      if (saved) candidates.push(saved);
    } catch (e) { /* storage unavailable */ }
    var nav = window.navigator;
    if (nav) {
      if (nav.languages && nav.languages.length) candidates = candidates.concat(nav.languages);
      if (nav.language) candidates.push(nav.language);
    }
    for (var i = 0; i < candidates.length; i++) {
      var hit = normalize(candidates[i]);
      if (hit) return hit;
    }
    return DEFAULT_LOCALE;
  }

  function localeMeta(code) {
    for (var i = 0; i < LOCALES.length; i++) {
      if (LOCALES[i].code === code) return LOCALES[i];
    }
    return LOCALES[0];
  }

  function t(key, vars) {
    var table = dict[current] || dict[DEFAULT_LOCALE];
    var value = table ? table[key] : undefined;
    if (value === undefined) value = dict[DEFAULT_LOCALE][key];
    if (value === undefined) return key;
    if (vars) {
      value = String(value).replace(/\{(\w+)\}/g, function (whole, name) {
        return vars[name] !== undefined && vars[name] !== null ? String(vars[name]) : whole;
      });
    }
    return value;
  }

  function formatDate(iso, withTime) {
    if (!iso) return "";
    var date = new Date(iso);
    if (isNaN(date.getTime())) return String(iso);
    try {
      return new Intl.DateTimeFormat(current, {
        year: "numeric", month: "short", day: "numeric",
        hour: withTime ? "2-digit" : undefined,
        minute: withTime ? "2-digit" : undefined
      }).format(date);
    } catch (e) {
      return date.toISOString().slice(0, withTime ? 16 : 10);
    }
  }

  /* ---------------- DOM application ---------------- */

  var TEXT_ATTRS = [
    ["data-i18n-html", null],
    ["data-i18n-placeholder", "placeholder"],
    ["data-i18n-aria", "aria-label"],
    ["data-i18n-title", "title"],
    ["data-i18n-alt", "alt"],
    ["data-i18n-content", "content"],
    ["data-i18n-value", "value"]
  ];

  function applyTree(root) {
    root = root || document;
    var i, el, key, value;
    var nodes = root.querySelectorAll("[data-i18n], [data-i18n-html]");
    for (i = 0; i < nodes.length; i++) {
      el = nodes[i];
      key = el.getAttribute("data-i18n-html") || el.getAttribute("data-i18n");
      value = t(key);
      if (el.hasAttribute("data-i18n-html") || /<[a-z]/i.test(value)) {
        el.innerHTML = value;
      } else {
        el.textContent = value;
      }
    }
    for (var a = 0; a < TEXT_ATTRS.length; a++) {
      var attr = TEXT_ATTRS[a][0];
      var target = TEXT_ATTRS[a][1];
      var attrNodes = root.querySelectorAll("[" + attr + "]");
      for (var n = 0; n < attrNodes.length; n++) {
        var val = t(attrNodes[n].getAttribute(attr));
        if (target) { attrNodes[n].setAttribute(target, val); }
        else { attrNodes[n].textContent = val; }
      }
    }
  }

  function applyLocale(code) {
    current = dict[code] ? code : DEFAULT_LOCALE;
    var meta = localeMeta(current);
    var html = document.documentElement;
    html.setAttribute("lang", current);
    html.setAttribute("dir", meta.dir);
    applyTree(document);
    updateSwitchers();
    try {
      window.dispatchEvent(new CustomEvent("jn:locale", { detail: { code: current } }));
    } catch (e) { /* very old browsers */ }
    for (var i = 0; i < localeHooks.length; i++) {
      try { localeHooks[i](current); } catch (e) { /* hook errors must not break the UI */ }
    }
  }

  function loadLocale(code) {
    if (dict[code]) return Promise.resolve();
    if (loading[code]) return loading[code];
    loading[code] = new Promise(function (resolve, reject) {
      var script = document.createElement("script");
      script.src = BASE_DIR + "i18n/" + code + ".js";
      script.onload = function () { resolve(); };
      script.onerror = function () {
        delete loading[code];
        reject(new Error("locale load failed: " + code));
      };
      document.head.appendChild(script);
    });
    return loading[code];
  }

  function setLocale(code, persist) {
    var target = normalize(code) || DEFAULT_LOCALE;
    if (persist !== false) {
      try { window.localStorage.setItem(STORAGE_KEY, target); } catch (e) { /* ignore */ }
    }
    if (dict[target]) { applyLocale(target); return Promise.resolve(); }
    return loadLocale(target).then(function () { applyLocale(target); }).catch(function () {
      return loadLocale(DEFAULT_LOCALE).then(function () { applyLocale(DEFAULT_LOCALE); });
    });
  }

  /* ---------------- language switcher ---------------- */

  function buildSwitcher(host) {
    if (host.dataset.jnLangBuilt === "1") return;
    host.dataset.jnLangBuilt = "1";
    if (host.className.indexOf("lang") === -1) {
      host.className = (host.className ? host.className + " " : "") + "lang";
    }
    var toggle = document.createElement("button");
    toggle.type = "button";
    toggle.className = "lang-toggle";
    toggle.setAttribute("aria-haspopup", "true");
    toggle.setAttribute("aria-expanded", "false");
    toggle.setAttribute("data-i18n-aria", "lang.switch");
    toggle.innerHTML =
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M3.6 9h16.8M3.6 15h16.8M12 3a15.3 15.3 0 0 1 0 18M12 3a15.3 15.3 0 0 0 0 18"/></svg>' +
      '<span data-lang-current>English</span>' +
      '<svg class="chev" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><path d="M6 9l6 6 6-6"/></svg>';
    var menu = document.createElement("div");
    menu.className = "lang-menu";
    menu.setAttribute("role", "menu");
    LOCALES.forEach(function (loc) {
      var item = document.createElement("button");
      item.type = "button";
      item.setAttribute("role", "menuitemradio");
      item.dataset.locale = loc.code;
      item.textContent = loc.name;
      item.addEventListener("click", function () {
        closeSwitcher(host);
        setLocale(loc.code);
      });
      menu.appendChild(item);
    });
    toggle.addEventListener("click", function (event) {
      event.stopPropagation();
      var open = host.classList.toggle("open");
      toggle.setAttribute("aria-expanded", open ? "true" : "false");
    });
    host.appendChild(toggle);
    host.appendChild(menu);
  }

  function closeSwitcher(host) {
    host.classList.remove("open");
    var toggle = host.querySelector(".lang-toggle");
    if (toggle) toggle.setAttribute("aria-expanded", "false");
  }

  function updateSwitchers() {
    var hosts = document.querySelectorAll("[data-lang-switcher]");
    for (var i = 0; i < hosts.length; i++) {
      var label = hosts[i].querySelector("[data-lang-current]");
      if (label) label.textContent = localeMeta(current).name;
      var items = hosts[i].querySelectorAll("[data-locale]");
      for (var j = 0; j < items.length; j++) {
        items[j].setAttribute("aria-checked", items[j].dataset.locale === current ? "true" : "false");
      }
    }
  }

  document.addEventListener("click", function (event) {
    var hosts = document.querySelectorAll(".lang.open");
    for (var i = 0; i < hosts.length; i++) {
      if (!hosts[i].contains(event.target)) closeSwitcher(hosts[i]);
    }
  });
  document.addEventListener("keydown", function (event) {
    if (event.key === "Escape") {
      var hosts = document.querySelectorAll(".lang.open");
      for (var i = 0; i < hosts.length; i++) closeSwitcher(hosts[i]);
    }
  });

  /* ---------------- init ---------------- */

  function init() {
    var hosts = document.querySelectorAll("[data-lang-switcher]");
    for (var i = 0; i < hosts.length; i++) buildSwitcher(hosts[i]);
    var target = detect();
    if (dict[target]) {
      applyLocale(target);
      return;
    }
    loadLocale(target).then(function () { applyLocale(target); }).catch(function () {
      loadLocale(DEFAULT_LOCALE).then(function () { applyLocale(DEFAULT_LOCALE); }).catch(function () {
        applyLocale(DEFAULT_LOCALE);
      });
    });
  }

  window.JNI18N = {
    LOCALES: LOCALES,
    dict: dict,
    t: t,
    apply: applyTree,
    setLocale: setLocale,
    formatDate: formatDate,
    onLocale: function (callback) { if (typeof callback === "function") localeHooks.push(callback); },
    locale: function () { return current; },
    isReady: function (code) { return !!dict[code || current]; }
  };

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }
})();
