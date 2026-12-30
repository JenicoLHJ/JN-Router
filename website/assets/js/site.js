/* JN-Router website — shared behavior (header, nav, reveal, copy, releases). */
(function () {
  "use strict";

  var REPO = "JenicoLHJ/JN-Router";
  var GITHUB_RELEASES = "https://github.com/" + REPO + "/releases/latest";

  function t(key, vars) {
    return window.JNI18N ? window.JNI18N.t(key, vars) : key;
  }

  /* ---------------- Session storage (shared with auth.js) ---------------- */
  var SESSION_KEY = "jn_router_session";
  window.JNSession = {
    get: function () {
      try {
        var raw = window.localStorage.getItem(SESSION_KEY);
        if (!raw) return null;
        var s = JSON.parse(raw);
        if (!s || !s.token) return null;
        if (s.expires_at && new Date(s.expires_at).getTime() < Date.now()) {
          window.JNSession.clear();
          return null;
        }
        return s;
      } catch (e) {
        return null;
      }
    },
    save: function (session) {
      try { window.localStorage.setItem(SESSION_KEY, JSON.stringify(session)); } catch (e) { /* ignore */ }
    },
    clear: function () {
      try { window.localStorage.removeItem(SESSION_KEY); } catch (e) { /* ignore */ }
    }
  };

  function updateNavAuth() {
    var link = document.getElementById("nav-auth-link");
    if (!link) return;
    var signedIn = !!window.JNSession.get();
    var onConsole = document.body && document.body.dataset.authRequired === "1";
    if (signedIn && !onConsole) {
      link.setAttribute("href", "console.html");
      link.setAttribute("data-i18n", "nav.console");
      link.textContent = t("nav.console");
    } else if (!signedIn && !onConsole) {
      link.setAttribute("href", "login.html");
      link.setAttribute("data-i18n", "nav.login");
      link.textContent = t("nav.login");
    }
  }
  window.JNUpdateNavAuth = updateNavAuth;

  /* ---------------- Header & nav ---------------- */
  var header = document.querySelector(".site-header");
  function onScroll() {
    if (!header) return;
    header.classList.toggle("scrolled", window.scrollY > 8);
  }
  onScroll();
  window.addEventListener("scroll", onScroll, { passive: true });

  var toggle = document.querySelector(".nav-toggle");
  var links = document.getElementById("site-nav");
  if (toggle && links) {
    toggle.addEventListener("click", function () {
      var open = links.classList.toggle("open");
      toggle.setAttribute("aria-expanded", open ? "true" : "false");
    });
    links.addEventListener("click", function (event) {
      if (event.target.closest("a")) {
        links.classList.remove("open");
        toggle.setAttribute("aria-expanded", "false");
      }
    });
    document.addEventListener("keydown", function (event) {
      if (event.key === "Escape") {
        links.classList.remove("open");
        toggle.setAttribute("aria-expanded", "false");
      }
    });
  }

  /* ---------------- Reveal on scroll ---------------- */
  var revealNodes = document.querySelectorAll(".reveal");
  if ("IntersectionObserver" in window && revealNodes.length) {
    var observer = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (entry.isIntersecting) {
          entry.target.classList.add("in");
          observer.unobserve(entry.target);
        }
      });
    }, { rootMargin: "0px 0px -8% 0px", threshold: 0.08 });
    revealNodes.forEach(function (node) { observer.observe(node); });
  } else {
    revealNodes.forEach(function (node) { node.classList.add("in"); });
  }

  /* ---------------- Copy buttons ---------------- */
  document.querySelectorAll(".codeblock").forEach(function (block) {
    var pre = block.querySelector("pre");
    var button = block.querySelector(".copy");
    if (!pre || !button) return;
    button.addEventListener("click", function () {
      var text = pre.innerText;
      var done = function () {
        var old = button.textContent;
        button.textContent = t("common.copied");
        window.setTimeout(function () { button.textContent = old; }, 1600);
      };
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(done).catch(function () { fallbackCopy(text, done); });
      } else {
        fallbackCopy(text, done);
      }
    });
  });

  function fallbackCopy(text, done) {
    var area = document.createElement("textarea");
    area.value = text;
    area.setAttribute("readonly", "");
    area.style.position = "fixed";
    area.style.opacity = "0";
    document.body.appendChild(area);
    area.select();
    try { document.execCommand("copy"); done(); } catch (error) { /* ignore */ }
    document.body.removeChild(area);
  }

  /* ---------------- {port} interpolation ---------------- */
  function applyPorts() {
    document.querySelectorAll("[data-port]").forEach(function (el) {
      var key = el.getAttribute("data-i18n");
      if (key) el.textContent = t(key, { port: el.getAttribute("data-port") });
    });
  }

  /* ---------------- Release hydration ---------------- */
  function formatSize(bytes) {
    if (!bytes || bytes <= 0) return "";
    var mb = bytes / (1024 * 1024);
    return mb >= 1024 ? (mb / 1024).toFixed(2) + " GB" : mb.toFixed(1) + " MB";
  }

  function basename(url) {
    return String(url || "").split("/").pop() || "";
  }

  function applyRelease(data) {
    if (!data || !data.version) return;
    document.querySelectorAll("[data-release-version]").forEach(function (el) {
      el.textContent = "v" + data.version;
    });
    document.querySelectorAll("[data-release-link]").forEach(function (el) {
      el.href = data.releaseURL || GITHUB_RELEASES;
    });
    if (data.publishedAt) {
      document.querySelectorAll("[data-release-date]").forEach(function (el) {
        var d = new Date(data.publishedAt);
        el.textContent = isNaN(d.getTime())
          ? String(data.publishedAt)
          : d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0") + "-" + String(d.getDate()).padStart(2, "0");
      });
    }
    var pairs = [["dmg", data.dmg], ["zip", data.zip], ["source", data.source]];
    pairs.forEach(function (pair) {
      var kind = pair[0];
      var asset = pair[1];
      if (!asset || !asset.url) return;
      document.querySelectorAll('[data-download="' + kind + '"]').forEach(function (el) {
        el.href = asset.url;
        el.setAttribute("data-resolved", "1");
      });
      var sizeEl = document.querySelector('[data-asset-size="' + kind + '"]');
      if (sizeEl && asset.size) sizeEl.textContent = formatSize(asset.size);
      var nameEl = document.querySelector('[data-asset-name="' + kind + '"]');
      if (nameEl) nameEl.textContent = basename(asset.url);
    });
  }

  function setStatus(text, kind) {
    var status = document.getElementById("dl-status");
    if (!status) return;
    status.textContent = text || "";
    status.className = "form-msg" + (kind ? " " + kind : "");
  }

  function hydrateFromServer() {
    return fetch("api/version.php", { cache: "no-store" })
      .then(function (response) { return response.ok ? response.json() : null; })
      .then(function (payload) {
        if (payload && payload.ok && payload.data && payload.data.version) {
          applyRelease(payload.data);
          setStatus("", "");
          return true;
        }
        return false;
      })
      .catch(function () { return false; });
  }

  function hydrateFromGitHub() {
    return fetch("https://api.github.com/repos/" + REPO + "/releases/latest", {
      headers: { Accept: "application/vnd.github+json" },
      cache: "no-store"
    })
      .then(function (response) { return response.ok ? response.json() : null; })
      .then(function (release) {
        if (!release || !release.tag_name) return false;
        var assets = Array.isArray(release.assets) ? release.assets : [];
        var find = function (predicate) {
          for (var i = 0; i < assets.length; i++) {
            if (predicate(String(assets[i].name || ""))) return assets[i];
          }
          return null;
        };
        var version = String(release.tag_name).replace(/^v/i, "");
        var zip = find(function (name) { return name.indexOf("JN-Router-") === 0 && name.endsWith(".zip") && name.indexOf("source") === -1; });
        var dmg = find(function (name) { return name.endsWith(".dmg"); });
        var source = find(function (name) { return name.indexOf("-source.tar.gz") !== -1; });
        applyRelease({
          version: version,
          publishedAt: release.published_at,
          releaseURL: release.html_url,
          zip: zip ? { url: zip.browser_download_url, size: zip.size } : null,
          dmg: dmg ? { url: dmg.browser_download_url, size: dmg.size } : null,
          source: source ? { url: source.browser_download_url } : null
        });
        setStatus("", "");
        return true;
      })
      .catch(function () { return false; });
  }

  if (document.querySelector("[data-release-version], [data-download]")) {
    hydrateFromServer()
      .then(function (done) { return done ? true : hydrateFromGitHub(); })
      .then(function (done) {
        if (!done) setStatus(t("dl.status.fail"), "err");
      });
  }

  /* ---------------- Locale-aware re-render ---------------- */
  if (window.JNI18N) {
    window.JNI18N.onLocale(function () {
      updateNavAuth();
      applyPorts();
      document.querySelectorAll(".codeblock .copy").forEach(function (button) {
        if (button.textContent !== t("common.copied")) button.textContent = t("common.copy");
      });
    });
  }
  applyPorts();
  updateNavAuth();
})();
