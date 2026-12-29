/* JN-Router website — progressive enhancement only. */
(function () {
  "use strict";

  var REPO = "JenicoLHJ/JN-Router";
  var RELEASES_URL = "https://github.com/" + REPO + "/releases/latest";

  // Header state
  var header = document.querySelector(".site-header");
  function onScroll() {
    if (!header) return;
    header.classList.toggle("scrolled", window.scrollY > 8);
  }
  onScroll();
  window.addEventListener("scroll", onScroll, { passive: true });

  // Mobile navigation
  var toggle = document.querySelector(".nav-toggle");
  var links = document.querySelector(".nav-links");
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

  // Reveal on scroll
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

  // Copy buttons for code blocks
  document.querySelectorAll(".codeblock").forEach(function (block) {
    var pre = block.querySelector("pre");
    var button = block.querySelector(".copy");
    if (!pre || !button) return;
    button.addEventListener("click", function () {
      var text = pre.innerText;
      var done = function () {
        var old = button.textContent;
        button.textContent = "已复制";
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

  // Syntax colouring (very small, stable tokenizer for our own snippets)
  document.querySelectorAll(".codeblock[data-lang] pre").forEach(function (pre) {
    var html = pre.innerHTML;
    // keep author-written snippets as-is; no unsafe innerHTML rewriting from user input.
    void html;
  });

  // Hydrate download links from the latest GitHub release.
  function formatSize(bytes) {
    if (!bytes || bytes <= 0) return "";
    var mb = bytes / (1024 * 1024);
    return mb >= 1024 ? (mb / 1024).toFixed(2) + " GB" : mb.toFixed(1) + " MB";
  }
  function hydrateRelease(release) {
    if (!release || !release.tag_name) return;
    var version = String(release.tag_name).replace(/^v/i, "");
    document.querySelectorAll("[data-release-version]").forEach(function (el) { el.textContent = "v" + version; });
    document.querySelectorAll("[data-release-link]").forEach(function (el) { el.href = release.html_url || RELEASES_URL; });
    if (release.published_at) {
      var date = new Date(release.published_at);
      if (!isNaN(date.getTime())) {
        var formatted = date.getFullYear() + "-" + String(date.getMonth() + 1).padStart(2, "0") + "-" + String(date.getDate()).padStart(2, "0");
        document.querySelectorAll("[data-release-date]").forEach(function (el) { el.textContent = formatted; });
      }
    }
    var assets = Array.isArray(release.assets) ? release.assets : [];
    assets.forEach(function (asset) {
      var name = String(asset.name || "");
      var url = asset.browser_download_url;
      if (!url) return;
      var kind = null;
      if (name.endsWith(".dmg")) kind = "dmg";
      else if (name.endsWith(".zip") && name.indexOf("JN-Router-") === 0 && name.indexOf("source") === -1) kind = "zip";
      else if (name.indexOf("-source.tar.gz") !== -1) kind = "source";
      if (!kind) return;
      document.querySelectorAll('[data-download="' + kind + '"]').forEach(function (el) {
        el.href = url;
        el.setAttribute("data-resolved", "1");
      });
      document.querySelectorAll('[data-asset-size="' + kind + '"]').forEach(function (el) {
        var size = formatSize(asset.size);
        if (size) el.textContent = size;
      });
      document.querySelectorAll('[data-asset-name="' + kind + '"]').forEach(function (el) { el.textContent = name; });
    });
  }
  if (document.querySelector("[data-download], [data-release-version], [data-release-link]")) {
    fetch("https://api.github.com/repos/" + REPO + "/releases/latest", {
      headers: { Accept: "application/vnd.github+json" },
      cache: "no-store"
    })
      .then(function (response) { return response.ok ? response.json() : null; })
      .then(function (release) { if (release) hydrateRelease(release); })
      .catch(function () { /* static fallback links remain valid */ });
  }
})();
