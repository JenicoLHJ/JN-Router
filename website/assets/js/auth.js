/* JN-Router website — authentication & console (JN ID OAuth 2.0 + PKCE, email codes, OTA heartbeat). */
(function () {
  "use strict";

  var API = "api/auth/";
  var VERSION_API = "api/version.php";
  var JNQJ_AUTHORIZE = "https://id.jnqj.net/oauth/authorize";
  var session = window.JNSession;

  function t(key, vars) {
    return window.JNI18N ? window.JNI18N.t(key, vars) : key;
  }

  function showMessage(el, text, kind) {
    if (!el) return;
    el.textContent = text || "";
    el.className = "form-msg" + (kind ? " " + kind : "");
  }

  function apiError(payload, fallbackStatus) {
    var code = (payload && payload.code) || "unknown";
    var message = t("api." + code);
    if (message === "api." + code) {
      message = (payload && payload.message) || t("api.unknown");
    }
    return message;
  }

  function randomString(length) {
    var alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~";
    var out = "";
    var randomValues = new Uint32Array(length);
    window.crypto.getRandomValues(randomValues);
    for (var i = 0; i < length; i++) out += alphabet[randomValues[i] % alphabet.length];
    return out;
  }

  function randomHex(bytes) {
    var arr = new Uint8Array(bytes);
    window.crypto.getRandomValues(arr);
    return Array.prototype.map.call(arr, function (b) { return ("0" + b.toString(16)).slice(-2); }).join("");
  }

  function base64Url(buffer) {
    var bytes = new Uint8Array(buffer);
    var binary = "";
    for (var i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
    return window.btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  }

  function authedFetch(url) {
    var s = session.get();
    return fetch(url, {
      headers: {
        Authorization: "Bearer " + (s ? s.token : ""),
        Accept: "application/json"
      }
    }).then(function (response) {
      return response.json().catch(function () { return null; }).then(function (payload) {
        if (!response.ok || !payload || payload.ok === false) {
          var error = new Error(apiError(payload, response.status));
          error.status = response.status;
          error.code = (payload && payload.code) || "network";
          if (!payload) error.code = "network";
          throw error;
        }
        return payload;
      });
    }, function () {
      var error = new Error(t("api.network"));
      error.code = "network";
      throw error;
    });
  }

  function postJson(url, body, withAuth) {
    var headers = { "Content-Type": "application/json", Accept: "application/json" };
    if (withAuth) {
      var s = session.get();
      if (s) headers.Authorization = "Bearer " + s.token;
    }
    return fetch(url, { method: "POST", headers: headers, body: JSON.stringify(body || {}) })
      .then(function (response) {
        return response.json().catch(function () { return null; }).then(function (payload) {
          if (!payload) {
            var err = new Error(t("api.network"));
            err.code = "network";
            throw err;
          }
          if (payload.ok !== true) {
            var error = new Error(apiError(payload));
            error.code = payload.code || "unknown";
            error.status = response.status;
            throw error;
          }
          return payload;
        });
      }, function () {
        var error = new Error(t("api.network"));
        error.code = "network";
        throw error;
      });
  }

  /* ================= Login page ================= */

  var jnqjButton = document.getElementById("btn-jnqj");
  if (jnqjButton) initLogin();

  function initLogin() {
    var params = new URLSearchParams(window.location.search);
    var next = params.get("next") || "console.html";
    var urlError = params.get("error");

    if (session.get()) {
      showMessage(document.getElementById("jnqj-msg"), t("login.signed_in"), "ok");
      window.setTimeout(function () { window.location.replace(next); }, 900);
      return;
    }

    var tabJnqj = document.getElementById("tab-jnqj");
    var tabEmail = document.getElementById("tab-email");
    var panelJnqj = document.getElementById("panel-jnqj");
    var panelEmail = document.getElementById("panel-email");

    function selectTab(which) {
      var jnqj = which === "jnqj";
      tabJnqj.setAttribute("aria-selected", jnqj ? "true" : "false");
      tabEmail.setAttribute("aria-selected", jnqj ? "false" : "true");
      panelJnqj.hidden = !jnqj;
      panelEmail.hidden = jnqj;
    }
    tabJnqj.addEventListener("click", function () { selectTab("jnqj"); });
    tabEmail.addEventListener("click", function () { selectTab("email"); });
    if (urlError) {
      selectTab("jnqj");
      showMessage(document.getElementById("jnqj-msg"), apiError({ code: urlError }), "err");
    }

    var cfg = null;
    var redirectUri = window.location.origin + "/callback.html";

    function renderNote() {
      var note = document.getElementById("jnqj-note");
      if (note) note.textContent = t("login.jnqj.note", { uri: redirectUri });
    }

    fetch(API + "config.php", { headers: { Accept: "application/json" } })
      .then(function (response) { return response.ok ? response.json() : null; })
      .then(function (payload) {
        cfg = payload && payload.ok ? payload.data : null;
        applyAvailability();
      })
      .catch(function () {
        cfg = null;
        applyAvailability();
      });

    function applyAvailability() {
      renderNote();
      var jnqjOn = !!(cfg && cfg.jnqj_enabled && cfg.jnqj_client_id);
      var emailOn = !!(cfg && cfg.email_enabled);
      if (!cfg) {
        showMessage(document.getElementById("jnqj-msg"), t("api.not_configured"), "err");
        jnqjButton.disabled = true;
        var sendBtn0 = document.getElementById("btn-send");
        if (sendBtn0) sendBtn0.disabled = true;
        return;
      }
      if (!jnqjOn) {
        jnqjButton.disabled = true;
        showMessage(document.getElementById("jnqj-msg"), t("api.jnqj_disabled"), "err");
        if (!emailOn) selectTab("email");
      }
      if (!emailOn) {
        var sendBtn = document.getElementById("btn-send");
        if (sendBtn) sendBtn.disabled = true;
        showMessage(document.getElementById("email-msg"), t("api.email_disabled"), "err");
        if (!jnqjOn) selectTab("email");
      }
    }

    jnqjButton.addEventListener("click", function () {
      if (!cfg || !cfg.jnqj_enabled || !cfg.jnqj_client_id) return;
      var verifier = randomString(64);
      var state = randomHex(16);
      var encoder = new TextEncoder();
      window.crypto.subtle.digest("SHA-256", encoder.encode(verifier)).then(function (digest) {
        var challenge = base64Url(digest);
        try {
          window.sessionStorage.setItem("jn_oauth", JSON.stringify({
            verifier: verifier,
            state: state,
            redirect: redirectUri,
            ts: Date.now()
          }));
        } catch (e) { /* sessionStorage unavailable — exchange will fail safely */ }
        var url = JNQJ_AUTHORIZE
          + "?response_type=code"
          + "&client_id=" + encodeURIComponent(cfg.jnqj_client_id)
          + "&redirect_uri=" + encodeURIComponent(redirectUri)
          + "&state=" + encodeURIComponent(state)
          + "&code_challenge=" + encodeURIComponent(challenge)
          + "&code_challenge_method=S256"
          + "&scope=basic+profile";
        jnqjButton.disabled = true;
        showMessage(document.getElementById("jnqj-msg"), t("login.jnqj.wait"), "");
        window.location.href = url;
      }).catch(function () {
        showMessage(document.getElementById("jnqj-msg"), t("api.unknown"), "err");
        jnqjButton.disabled = false;
      });
    });

    /* ---- Email code flow ---- */
    var emailForm = document.getElementById("email-form");
    var codeForm = document.getElementById("code-form");
    var emailInput = document.getElementById("email-input");
    var codeInput = document.getElementById("code-input");
    var sendBtn = document.getElementById("btn-send");
    var verifyBtn = document.getElementById("btn-verify");
    var resendBtn = document.getElementById("btn-resend");
    var emailMsg = document.getElementById("email-msg");
    var countdownTimer = null;

    function startCountdown(seconds) {
      var remaining = Math.max(1, Math.floor(seconds));
      if (countdownTimer) window.clearInterval(countdownTimer);
      resendBtn.disabled = true;
      resendBtn.textContent = t("login.email.resend", { s: remaining });
      countdownTimer = window.setInterval(function () {
        remaining -= 1;
        if (remaining <= 0) {
          window.clearInterval(countdownTimer);
          countdownTimer = null;
          resendBtn.disabled = false;
          resendBtn.textContent = t("login.email.send");
        } else {
          resendBtn.textContent = t("login.email.resend", { s: remaining });
        }
      }, 1000);
    }

    function sendCode() {
      var email = (emailInput.value || "").trim();
      if (!email) {
        showMessage(emailMsg, t("api.invalid_email"), "err");
        return;
      }
      sendBtn.disabled = true;
      sendBtn.textContent = t("login.email.sending");
      showMessage(emailMsg, "", "");
      postJson(API + "send-code.php", { email: email }, false).then(function (payload) {
        sendBtn.disabled = false;
        sendBtn.textContent = t("login.email.send");
        emailForm.hidden = true;
        codeForm.hidden = false;
        if (codeInput) codeInput.focus();
        showMessage(emailMsg, "", "");
        var data = payload.data || {};
        startCountdown(data.resend_after || 60);
      }).catch(function (error) {
        sendBtn.disabled = false;
        sendBtn.textContent = t("login.email.send");
        showMessage(emailMsg, error.message || t("api.unknown"), "err");
      });
    }

    emailForm.addEventListener("submit", function (event) {
      event.preventDefault();
      sendCode();
    });

    resendBtn.addEventListener("click", function () {
      if (resendBtn.disabled) return;
      sendCode();
    });

    codeForm.addEventListener("submit", function (event) {
      event.preventDefault();
      var email = (emailInput.value || "").trim();
      var code = (codeInput.value || "").replace(/\s+/g, "");
      if (!/^\d{6}$/.test(code)) {
        showMessage(emailMsg, t("api.invalid_code"), "err");
        return;
      }
      verifyBtn.disabled = true;
      verifyBtn.textContent = t("login.email.verifying");
      showMessage(emailMsg, "", "");
      postJson(API + "verify-code.php", { email: email, code: code }, false).then(function (payload) {
        if (payload.data && payload.data.token) {
          session.save(payload.data);
          showMessage(emailMsg, "", "ok");
          window.location.replace(next);
          return;
        }
        verifyBtn.disabled = false;
        verifyBtn.textContent = t("login.email.verify");
        showMessage(emailMsg, t("api.login_failed"), "err");
      }).catch(function (error) {
        verifyBtn.disabled = false;
        verifyBtn.textContent = t("login.email.verify");
        showMessage(emailMsg, error.message || t("api.unknown"), "err");
      });
    });

    if (codeInput) {
      codeInput.addEventListener("input", function () {
        codeInput.value = codeInput.value.replace(/[^0-9]/g, "").slice(0, 6);
      });
    }

    if (window.JNI18N) {
      window.JNI18N.onLocale(function () {
        renderNote();
        if (countdownTimer === null && resendBtn && !resendBtn.disabled) {
          resendBtn.textContent = t("login.email.send");
        }
      });
    }
  }

  /* ================= Callback page ================= */

  if (document.getElementById("cb-msg")) initCallback();

  function initCallback() {
    var msg = document.getElementById("cb-msg");
    var params = new URLSearchParams(window.location.search);

    function fail(code) {
      showMessage(msg, apiError({ code: code }), "err");
      window.setTimeout(function () {
        window.location.replace("login.html?error=" + encodeURIComponent(code || "unknown"));
      }, 2600);
    }

    if (params.get("error")) {
      fail(params.get("error") === "access_denied" ? "jnqj_failed" : params.get("error"));
      return;
    }

    var saved = null;
    try {
      saved = JSON.parse(window.sessionStorage.getItem("jn_oauth") || "null");
    } catch (e) { saved = null; }

    var code = params.get("code");
    var state = params.get("state");
    if (!code || !saved || !saved.verifier || !state || state !== saved.state) {
      fail("state_mismatch");
      return;
    }

    postJson(API + "jnqj/exchange.php", {
      code: code,
      code_verifier: saved.verifier,
      redirect_uri: saved.redirect || (window.location.origin + "/callback.html")
    }, false).then(function (payload) {
      if (!payload.data || !payload.data.token) {
        fail("jnqj_failed");
        return;
      }
      try { window.sessionStorage.removeItem("jn_oauth"); } catch (e) { /* ignore */ }
      session.save(payload.data);
      showMessage(msg, "", "ok");
      window.location.replace("console.html");
    }).catch(function (error) {
      fail(error.code || "jnqj_failed");
    });
  }

  /* ================= Console page ================= */

  if (document.body && document.body.dataset.authRequired === "1") initConsole();

  function initConsole() {
    var current = session.get();
    if (!current) {
      var page = window.location.pathname.split("/").pop() || "console.html";
      window.location.replace("login.html?next=" + encodeURIComponent(page));
      return;
    }

    var welcome = document.getElementById("console-welcome");
    var accProvider = document.getElementById("acc-provider");
    var accEmail = document.getElementById("acc-email");
    var accVerified = document.getElementById("acc-verified");
    var accSession = document.getElementById("acc-session");
    var ring = document.getElementById("hb-ring");
    var count = document.getElementById("hb-count");
    var statusDot = document.getElementById("hb-status");
    var statusText = document.getElementById("hb-status-text");
    var versionEl = document.getElementById("hb-version");
    var publishedEl = document.getElementById("hb-published");
    var lastEl = document.getElementById("hb-last");
    var nextEl = document.getElementById("hb-next");
    var checkBtn = document.getElementById("hb-check");
    var logoutBtn = document.getElementById("btn-logout");

    function formatDate(iso, withTime) {
      return window.JNI18N ? window.JNI18N.formatDate(iso, withTime) : String(iso || "");
    }

    function renderAccount(user, expiresAt) {
      if (!user) return;
      if (welcome) welcome.textContent = t("console.welcome", { name: user.display_name || user.email || "" });
      if (accProvider) accProvider.textContent = t(user.provider === "jnqj" ? "console.account.provider.jnqj" : "console.account.provider.email");
      if (accEmail) accEmail.textContent = user.email || "—";
      if (accVerified) accVerified.textContent = user.verified ? t("console.yes") : t("console.no");
      if (accSession) accSession.textContent = expiresAt ? formatDate(expiresAt, true) : "—";
    }

    renderAccount(current.user, current.expires_at);

    /* Server-side validation; bounce to login when the session is gone. */
    authedFetch(API + "me.php").then(function (payload) {
      if (payload.data && payload.data.user) renderAccount(payload.data.user, payload.data.expires_at);
    }).catch(function (error) {
      if (error.status === 401 || error.code === "unauthorized" || error.code === "network") {
        if (error.code === "unauthorized" || error.status === 401) {
          session.clear();
          window.location.replace("login.html");
        }
      }
    });

    /* ---- OTA heartbeat monitor (60s cycle, mirrors the server cache) ---- */
    var RING_LENGTH = 326.73;
    var PERIOD = 60;
    var remaining = PERIOD;
    var heartbeatTimer = null;
    var checkInFlight = false;

    function renderRing() {
      if (ring) ring.style.strokeDashoffset = String(RING_LENGTH * (1 - remaining / PERIOD));
      if (count) count.textContent = String(remaining);
      if (nextEl) nextEl.textContent = t("console.ota.next", { s: remaining });
    }

    function setStatus(kind) {
      if (!statusDot || !statusText) return;
      statusDot.classList.remove("monitoring", "error");
      if (kind === "error") {
        statusDot.classList.add("error");
        statusText.textContent = t("console.ota.error");
      } else if (kind === "checking") {
        statusText.textContent = t("console.ota.checking");
      } else {
        statusDot.classList.add("monitoring");
        statusText.textContent = t("console.ota.monitoring");
      }
    }

    function fetchVersion() {
      if (checkInFlight) return;
      checkInFlight = true;
      setStatus("checking");
      fetch(VERSION_API, { cache: "no-store" })
        .then(function (response) { return response.ok ? response.json() : null; })
        .then(function (payload) {
          if (!payload || !payload.ok || !payload.data) throw new Error("bad payload");
          var data = payload.data;
          if (versionEl) versionEl.textContent = "v" + data.version;
          if (publishedEl) publishedEl.textContent = data.publishedAt ? formatDate(data.publishedAt, false) : "—";
          if (lastEl) lastEl.textContent = data.checkedAt ? formatDate(data.checkedAt, true) : formatDate(new Date().toISOString(), true);
          setStatus("ok");
        })
        .catch(function () { setStatus("error"); })
        .then(function () { checkInFlight = false; });
    }

    function tick() {
      remaining -= 1;
      if (remaining <= 0) {
        remaining = PERIOD;
        fetchVersion();
      }
      renderRing();
    }

    fetchVersion();
    renderRing();
    heartbeatTimer = window.setInterval(tick, 1000);

    if (checkBtn) {
      checkBtn.addEventListener("click", function () {
        remaining = PERIOD;
        renderRing();
        fetchVersion();
      });
    }

    if (logoutBtn) {
      logoutBtn.addEventListener("click", function () {
        logoutBtn.disabled = true;
        postJson(API + "logout.php", {}, true).catch(function () { /* best effort */ }).then(function () {
          session.clear();
          if (heartbeatTimer) window.clearInterval(heartbeatTimer);
          window.location.replace("login.html");
        });
      });
    }

    if (window.JNI18N) {
      window.JNI18N.onLocale(function () {
        var s = session.get();
        if (s) renderAccount(s.user, s.expires_at);
        renderRing();
        if (statusText) {
          if (statusDot && statusDot.classList.contains("error")) statusText.textContent = t("console.ota.error");
          else if (statusDot && statusDot.classList.contains("monitoring")) statusText.textContent = t("console.ota.monitoring");
        }
      });
    }

    window.addEventListener("beforeunload", function () {
      if (heartbeatTimer) window.clearInterval(heartbeatTimer);
    });
  }
})();
