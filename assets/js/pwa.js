(() => {
  "use strict";

  const CURRENT_VERSION = "18.56.247";
  const VERSION_ENDPOINT = "./version.json";
  const UPDATE_CHECK_INTERVAL_MS = 15 * 60 * 1000;
  const isNative = Boolean(window.Capacitor?.isNativePlatform?.());
  const isStandalone = () => window.matchMedia("(display-mode: standalone)").matches || window.navigator.standalone === true;
  let deferredPrompt = null;
  let serviceWorkerRegistration = null;
  let updateInProgress = false;
  // Bound automatic stale-runtime recovery across page reloads. A storage failure must never cause a reload loop.
  function claimAutomaticRecovery(target) {
    if (!target || compareVersions(target, CURRENT_VERSION) <= 0) return false;
    try {
      // A recovery navigation already carrying this target is a second, independent guard.
      // It also protects against a reset of the persistent recovery marker.
      const attempted = new URL(location.href).searchParams.get("release");
      if (attempted && compareVersions(attempted, target) >= 0) return false;
      const key = "kyumAutomaticRecoveryAttempt";
      if (localStorage.getItem(key) === target) return false;
      localStorage.setItem(key, target);
      return localStorage.getItem(key) === target;
    } catch (_) { return false; }
  }
  const updateState = {
    checking: false,
    lastCheckedAt: null,
    lastError: null,
    latestRelease: null,
    manifest: null
  };

  const t = (key, vars = {}) => window.PetatoeLocalization?.t?.(key, vars) || key;

  function localizedReleaseTitle(release) {
    if (window.PetatoeLocalization?.getLanguage?.() === "en" && release?.titleEn) return release.titleEn;
    return release?.titleI18nKey ? t(release.titleI18nKey) : (release?.title || t("pwa.update.title"));
  }

  function localizedReleaseNotes(release) {
    if (window.PetatoeLocalization?.getLanguage?.() === "en" && Array.isArray(release?.notesEn)) return release.notesEn;
    const keys = Array.isArray(release?.notesI18nKeys) ? release.notesI18nKeys.filter(Boolean) : [];
    if (keys.length) return keys.map(key => t(key));
    return Array.isArray(release?.notes) ? release.notes : [];
  }

  function renderReleaseMetadata(dialog, release) {
    if (!dialog || !release) return;
    const title = dialog.querySelector("[data-update-title]");
    if (title) title.textContent = localizedReleaseTitle(release);
    const notes = dialog.querySelector("[data-update-notes]");
    if (notes) notes.replaceChildren(...localizedReleaseNotes(release).map(note => {
      const item = document.createElement("li");
      item.textContent = note;
      return item;
    }));
  }

  function applyPwaLocalization() {
    const banner = document.getElementById("pwaInstallBanner");
    if (banner) {
      const title = banner.querySelector("[data-pwa-install-title]");
      const note = banner.querySelector("[data-pwa-install-note]");
      const action = banner.querySelector("[data-pwa-install]");
      const close = banner.querySelector("[data-pwa-dismiss]");
      if (title) title.textContent = t("pwa.install.title");
      if (note) note.textContent = t("pwa.install.note");
      if (action) action.textContent = t("pwa.install.action");
      if (close) close.setAttribute("aria-label", t("pwa.common.close"));
    }
    document.querySelectorAll(".pwa-ios-hint").forEach(hint => {
      const title = hint.querySelector("[data-pwa-ios-title]");
      const note = hint.querySelector("[data-pwa-ios-note]");
      const close = hint.querySelector("button");
      if (title) title.textContent = t("pwa.ios.title");
      if (note) note.textContent = t("pwa.ios.note");
      if (close) close.setAttribute("aria-label", t("pwa.common.close"));
    });
    const dialog = document.getElementById("kyumUpdateDialog");
    if (dialog) {
      const shell = dialog.querySelector(".kyum-update-shell");
      if (shell) shell.dir = document.documentElement.dir || "rtl";
      const versionLabel = dialog.querySelector("[data-update-version-label]");
      const now = dialog.querySelector("[data-update-now]");
      const later = dialog.querySelector("[data-update-later]");
      if (versionLabel) versionLabel.firstChild.textContent = `${t("pwa.update.newVersion")} `;
      if (now) now.textContent = t("pwa.update.action");
      if (later) later.textContent = t("pwa.update.later");
      if (updateState.latestRelease) renderReleaseMetadata(dialog, updateState.latestRelease);
      else {
        const title = dialog.querySelector("[data-update-title]");
        if (title) title.textContent = t("pwa.update.title");
      }
    }
  }

  function emitUpdateState() {
    window.dispatchEvent(new CustomEvent("kyum-update-state", { detail: { ...updateState } }));
  }

  window.KYUM_RELEASE_VERSION = CURRENT_VERSION;

  function normalizeVersion(value) {
    return String(value || "0").trim().replace(/^v/i, "").split(".").map(part => Number.parseInt(part, 10) || 0);
  }

  function compareVersions(left, right) {
    const a = normalizeVersion(left);
    const b = normalizeVersion(right);
    const length = Math.max(a.length, b.length);
    for (let index = 0; index < length; index += 1) {
      const delta = (a[index] || 0) - (b[index] || 0);
      if (delta !== 0) return delta > 0 ? 1 : -1;
    }
    return 0;
  }

  function readExpectedRelease() {
    try {
      return String(localStorage.getItem("kyumExpectedRelease") || "").trim();
    } catch (_) {
      return "";
    }
  }

  function clearCompletedUpdateMarker() {
    const expectedRelease = readExpectedRelease();
    if (!expectedRelease || compareVersions(CURRENT_VERSION, expectedRelease) < 0) return;
    try {
      localStorage.removeItem("kyumExpectedRelease");
      localStorage.removeItem("kyumUpdateRequestedAt");
      localStorage.removeItem("kyumAutomaticRecoveryAttempt");
      localStorage.setItem("kyumActiveRelease", CURRENT_VERSION);
    } catch (_) {}
  }

  function createInstallBanner() {
    if (document.getElementById("pwaInstallBanner") || isStandalone()) return null;
    const banner = document.createElement("aside");
    banner.id = "pwaInstallBanner";
    banner.className = "pwa-install-banner";
    banner.hidden = true;
    banner.innerHTML = `
      <div class="pwa-install-icon" aria-hidden="true"><img src="assets/images/icon-128x128.png" alt=""></div>
      <div class="pwa-install-copy"><strong data-pwa-install-title>${t("pwa.install.title")}</strong><span data-pwa-install-note>${t("pwa.install.note")}</span></div>
      <button type="button" class="pwa-install-action" data-pwa-install>${t("pwa.install.action")}</button>
      <button type="button" class="pwa-install-close" data-pwa-dismiss aria-label="${t("pwa.common.close")}">×</button>`;
    document.body.appendChild(banner);
    banner.querySelector("[data-pwa-dismiss]").addEventListener("click", () => {
      banner.hidden = true;
      sessionStorage.setItem("kyumPwaInstallDismissed", "1");
    });
    banner.querySelector("[data-pwa-install]").addEventListener("click", async () => {
      if (!deferredPrompt) return;
      deferredPrompt.prompt();
      await deferredPrompt.userChoice;
      deferredPrompt = null;
      banner.hidden = true;
    });
    return banner;
  }

  function showIosHint() {
    const ios = /iphone|ipad|ipod/i.test(navigator.userAgent);
    if (!ios || isStandalone() || sessionStorage.getItem("kyumPwaIosHintDismissed")) return;
    const hint = document.createElement("aside");
    hint.className = "pwa-ios-hint";
    hint.innerHTML = `<strong data-pwa-ios-title>${t("pwa.ios.title")}</strong><span data-pwa-ios-note>${t("pwa.ios.note")}</span><button type="button" aria-label="${t("pwa.common.close")}">×</button>`;
    document.body.appendChild(hint);
    hint.querySelector("button").addEventListener("click", () => {
      sessionStorage.setItem("kyumPwaIosHintDismissed", "1");
      hint.remove();
    });
  }

  function openShortcutView() {
    const view = new URLSearchParams(location.search).get("view");
    if (!view) return;
    let attempts = 0;
    const timer = window.setInterval(() => {
      const target = document.querySelector(`.nav-item[data-view="${CSS.escape(view)}"]`);
      if (target && !target.classList.contains("hidden")) {
        target.click();
        window.clearInterval(timer);
        history.replaceState({}, document.title, location.pathname + location.hash);
      } else if (++attempts >= 20) {
        window.clearInterval(timer);
      }
    }, 300);
  }

  function ensureUpdateDialog() {
    let dialog = document.getElementById("kyumUpdateDialog");
    if (dialog) return dialog;
    dialog = document.createElement("dialog");
    dialog.id = "kyumUpdateDialog";
    dialog.className = "kyum-update-dialog";
    dialog.innerHTML = `
      <div class="kyum-update-shell" dir="${document.documentElement.dir || "rtl"}">
        <div class="kyum-update-icon" aria-hidden="true">↻</div>
        <h2 data-update-title>${t("pwa.update.title")}</h2>
        <p class="kyum-update-version" data-update-version-label>${t("pwa.update.newVersion")} <strong data-update-version></strong></p>
        <ul class="kyum-update-notes" data-update-notes></ul>
        <p class="kyum-update-status" data-update-status hidden></p>
        <div class="kyum-update-actions">
          <button type="button" class="primary-btn kyum-update-now" data-update-now>${t("pwa.update.action")}</button>
          <button type="button" class="secondary-btn kyum-update-later" data-update-later>${t("pwa.update.later")}</button>
        </div>
      </div>`;
    document.body.appendChild(dialog);
    dialog.addEventListener("cancel", event => {
      if (dialog.dataset.forceUpdate === "true") event.preventDefault();
    });
    dialog.querySelector("[data-update-later]").addEventListener("click", () => dialog.close());
    dialog.querySelector("[data-update-now]").addEventListener("click", () => activateLatestVersion(dialog));
    return dialog;
  }

  function showUpdateDialog(release) {
    const dialog = ensureUpdateDialog();
    dialog.dataset.forceUpdate = String(Boolean(release.forceUpdate));
    renderReleaseMetadata(dialog, release);
    dialog.querySelector("[data-update-version]").textContent = `v${release.version}`;
    const laterButton = dialog.querySelector("[data-update-later]");
    laterButton.hidden = Boolean(release.forceUpdate);
    dialog.querySelector("[data-update-status]").hidden = true;
    dialog.querySelector("[data-update-now]").disabled = false;
    if (!dialog.open) dialog.showModal();
  }

  async function fetchLatestRelease() {
    const separator = VERSION_ENDPOINT.includes("?") ? "&" : "?";
    const response = await fetch(`${VERSION_ENDPOINT}${separator}t=${Date.now()}`, {
      cache: "no-store",
      headers: { "Cache-Control": "no-cache" }
    });
    if (!response.ok) throw new Error(`Version request failed: ${response.status}`);
    const manifest = await response.json();
    updateState.manifest = manifest;
    window.KYUM_RELEASE_BUILD = manifest.build || null;
    return manifest;
  }

  async function checkForUpdate({ silent = true, showDialog = true } = {}) {
    if (isNative || location.protocol === "file:" || updateInProgress || updateState.checking) return null;
    updateState.checking = true;
    updateState.lastError = null;
    emitUpdateState();
    if (!navigator.onLine) {
      updateState.checking = false;
      updateState.lastCheckedAt = new Date().toISOString();
      updateState.lastError = "offline";
      emitUpdateState();
      return null;
    }
    try {
      const release = await fetchLatestRelease();
      updateState.lastCheckedAt = new Date().toISOString();
      updateState.latestRelease = release?.version && compareVersions(release.version, CURRENT_VERSION) > 0 ? release : null;
      if (updateState.latestRelease && showDialog) {
        const expectedRelease = readExpectedRelease();
        if (expectedRelease && compareVersions(expectedRelease, updateState.latestRelease.version) >= 0) {
          // At most one automatic reload per target release. If still stale, leave the app usable and allow explicit retry.
          if (!claimAutomaticRecovery(expectedRelease)) {
            updateState.lastError = "stale_runtime_manual_retry";
            showUpdateDialog(updateState.latestRelease);
            return updateState.latestRelease;
          }
          updateInProgress = true;
          await withTimeout(clearApplicationCaches(), 5000).catch(() => undefined);
          await withTimeout(unregisterServiceWorkers(), 5000).catch(() => undefined);
          window.setTimeout(() => reloadWithCacheBuster(expectedRelease), 100);
          return updateState.latestRelease;
        }
        showUpdateDialog(updateState.latestRelease);
      }
      return updateState.latestRelease;
    } catch (error) {
      updateState.lastCheckedAt = new Date().toISOString();
      updateState.lastError = error?.message || "update_check_failed";
      updateState.latestRelease = null;
      if (!silent) console.warn("PETATOE update check failed", error);
      return null;
    } finally {
      updateState.checking = false;
      emitUpdateState();
    }
  }

  async function clearApplicationCaches() {
    if (!("caches" in window)) return;
    const keys = await caches.keys();
    await Promise.all(keys.filter(key => key.startsWith("petatoe-pwa-")).map(key => caches.delete(key)));
  }

  function reloadWithCacheBuster(targetVersion = "") {
    const url = new URL(location.href);
    url.searchParams.set("updated", Date.now().toString());
    if (targetVersion) url.searchParams.set("release", targetVersion);
    location.replace(url.toString());
  }

  function withTimeout(promise, timeoutMs = 5000) {
    return Promise.race([
      promise,
      new Promise((_, reject) => window.setTimeout(() => reject(new Error("update_timeout")), timeoutMs))
    ]);
  }

  async function unregisterServiceWorkers() {
    if (!("serviceWorker" in navigator)) return;
    const registrations = await navigator.serviceWorker.getRegistrations();
    await Promise.all(registrations.map(registration => registration.unregister().catch(() => false)));
    serviceWorkerRegistration = null;
  }

  async function activateLatestVersion(dialog) {
    if (updateInProgress) return;
    updateInProgress = true;
    const button = dialog.querySelector("[data-update-now]");
    const status = dialog.querySelector("[data-update-status]");
    button.disabled = true;
    status.hidden = false;
    status.textContent = t("pwa.update.activating");

    try {
      const targetVersion = updateState.latestRelease?.version || updateState.manifest?.version || "";
      status.textContent = t("pwa.update.clearing");

      // A hard reset is required on iOS standalone PWAs because an already active
      // service worker may keep serving the previous JavaScript bundle even after
      // registration.update() succeeds.
      await withTimeout(clearApplicationCaches(), 5000).catch(() => undefined);
      await withTimeout(unregisterServiceWorkers(), 5000).catch(() => undefined);
      await withTimeout(clearApplicationCaches(), 5000).catch(() => undefined);

      try {
        localStorage.setItem("kyumExpectedRelease", targetVersion);
        localStorage.removeItem("kyumAutomaticRecoveryAttempt");
        localStorage.setItem("kyumUpdateRequestedAt", new Date().toISOString());
      } catch (_) {}

      status.textContent = t("pwa.update.restarting");
      window.setTimeout(() => reloadWithCacheBuster(targetVersion), 250);
    } catch (error) {
      console.error("PETATOE update activation failed", error);
      status.textContent = t("pwa.update.failed");
      button.disabled = false;
      updateInProgress = false;
    }
  }

  async function registerServiceWorker() {
    if (!("serviceWorker" in navigator) || location.protocol === "file:" || isNative) return;
    try {
      serviceWorkerRegistration = await navigator.serviceWorker.register(`./service-worker.js?v=${encodeURIComponent(CURRENT_VERSION)}`, { scope: "./", updateViaCache: "none" });
      await serviceWorkerRegistration.update();
      serviceWorkerRegistration.addEventListener("updatefound", () => {
        const worker = serviceWorkerRegistration.installing;
        worker?.addEventListener("statechange", () => {
          if (worker.state === "installed" && navigator.serviceWorker.controller) checkForUpdate({ silent: true, showDialog: false });
        });
      });
    } catch (error) {
      console.warn("PETATOE PWA registration failed", error);
    }
  }

  window.KYUM_UPDATE = Object.freeze({
    currentVersion: CURRENT_VERSION,
    check: () => checkForUpdate({ silent: false }),
    checkDetailed: async () => {
      await checkForUpdate({ silent: false, showDialog: false });
      return { ...updateState };
    },
    getStatus: () => ({ ...updateState }),
    updateNow: release => {
      if (release) showUpdateDialog(release);
    },
    clearCaches: clearApplicationCaches,
    reload: reloadWithCacheBuster
  });

  window.addEventListener("beforeinstallprompt", event => {
    event.preventDefault();
    deferredPrompt = event;
    if (sessionStorage.getItem("kyumPwaInstallDismissed")) return;
    const banner = createInstallBanner();
    if (banner) banner.hidden = false;
  });

  window.addEventListener("appinstalled", () => {
    deferredPrompt = null;
    document.getElementById("pwaInstallBanner")?.remove();
  });

  window.addEventListener("online", () => {
    document.documentElement.classList.remove("is-offline");
    checkForUpdate({ silent: true, showDialog: false });
  });
  window.addEventListener("offline", () => document.documentElement.classList.add("is-offline"));
  window.addEventListener("petatoe-language-changed", applyPwaLocalization);
  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "visible") checkForUpdate({ silent: true, showDialog: false });
  });

  window.addEventListener("kyum-view-changed", () => {
    if (updateInProgress || document.getElementById("kyumUpdateDialog")?.open) return;
    if (updateState.latestRelease) showUpdateDialog(updateState.latestRelease);
    else checkForUpdate({ silent: true, showDialog: true });
  });

  document.addEventListener("DOMContentLoaded", async () => {
    if (!navigator.onLine) document.documentElement.classList.add("is-offline");
    clearCompletedUpdateMarker();
    await registerServiceWorker();
    openShortcutView();
    checkForUpdate({ silent: true, showDialog: true });
    window.setInterval(() => checkForUpdate({ silent: true, showDialog: false }), UPDATE_CHECK_INTERVAL_MS);
    setTimeout(showIosHint, 1800);
  });
})();
