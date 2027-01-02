const CACHE_VERSION = "petatoe-pwa-18-56-279-oversight";
const APP_SHELL_CACHE = `${CACHE_VERSION}-shell`;
const RUNTIME_CACHE = `${CACHE_VERSION}-runtime`;
const VENDOR_CACHE = `${CACHE_VERSION}-vendor`;
const OFFLINE_URL = "./offline.html";

// Core files must be available for an offline boot. Optional files are cached
// independently so one missing asset can never abort the entire installation.
const CORE_APP_SHELL = [
  "./",
  "./index.html",
  "./offline.html",
  "./site.webmanifest",
  "./version.json",
  "./assets/css/daftra-foundation.css",
  "./assets/js/daftra-foundation.js",
  "./assets/js/daftra-executive-core.js",
  "./assets/js/daftra-executive.js",
  "./assets/js/daftra-financial-bi.js",
  "./assets/js/daftra-expenses.js",
  "./assets/js/daftra-expense-import.mjs",
  "./assets/css/daftra-executive.css",
  "./assets/js/daftra-invoice-workspace.js",
  "./assets/css/daftra-invoice-workspace.css",
  "./assets/js/daftra-engine.js",
  "./assets/js/daftra-read-sync.js",
  "./assets/css/obligations.css",
  "./assets/css/obligations-mobile.css",
  "./assets/js/obligations-service.js",
  "./assets/js/obligations-export.js",
  "./assets/js/obligations.js",
  "./assets/js/obligations-mobile.js",
  "./assets/css/style.css",
  "./assets/css/mobile.css",
  "./assets/css/responsive-foundation.css",
  "./assets/css/core-screens-responsive.css",
  "./assets/css/daily-reports-responsive.css",
  "./assets/css/mobile-shell-touch-certification.css",
  "./assets/css/tablet-desktop-certification.css",
  "./assets/css/installations-foundation.css",
  "./assets/css/installation-requests.css",
  "./assets/css/installation-request-inline-dialogs.css",
  "./assets/css/installation-scheduling.css",
  "./assets/css/installation-execution.css",
  "./assets/css/installation-completion.css",
  "./assets/css/appointment-contact-data.css",
  "./assets/css/appointment-historical-import.css",
  "./assets/css/installation-operations-reports.css",
  "./assets/css/installation-dashboard-settings.css",
  "./assets/css/mobile-theme-canonical.css",
  "./assets/css/sales-invoices.css",
  "./assets/css/sales-reports.css",
  "./assets/css/sea-vibe.css",
  "./assets/css/vehicle-treasury.css",
  "./assets/css/payroll.css",
  "./assets/css/global-typography-certification.css",
  "./assets/css/notification-center.css",
  "./assets/css/translation-center.css",
  "./assets/css/petatoe-navigation-shell.css",
  "./assets/js/offline-session-store.js",
  "./assets/js/supabase-client.js",
  "./assets/js/geographic-address.js",
  "./assets/js/permissions.js",
  "./assets/js/permission-engine.js",
  "./assets/js/localization-center-service.js",
  "./assets/js/localization-center.js",
  "./assets/js/translation-center.js",
  "./assets/js/data-access-scope.js",
  "./assets/js/smart-cache.js",
  "./assets/css/attachment-management.css",
  "./assets/js/attachment-management.js",
  "./assets/js/attachment-pdf.mjs",
  "./assets/fonts/am1/DejaVuSans.ttf",
  "./assets/vendor/noble-hashes-2.0.1/sha2.js",
  "./assets/vendor/noble-hashes-2.0.1/md.js",
  "./assets/vendor/noble-hashes-2.0.1/u64.js",
  "./assets/vendor/noble-hashes-2.0.1/utils.js",
  "./assets/js/offline-read-cache.js",
  "./assets/js/cache-dependency-engine.js",
  "./assets/js/read-batches.js",
  "./assets/js/sync-engine.js",
  "./assets/js/sync-retention.js",
  "./assets/js/offline-queue.js",
  "./assets/js/sync-recovery-center.js",
  "./assets/js/permissions-service.js",
  "./assets/js/notification-center-service.js",
  "./assets/js/auth-session.js",
  "./assets/js/reference-data-service.js",
  "./assets/js/customers-service.js",
  "./assets/js/followups-service.js",
  "./assets/js/quotations-service.js",
  "./assets/js/installations-service.js",
  "./assets/js/appointment-contact-data-service.js",
  "./assets/js/appointment-historical-import-service.js",
  "./assets/js/financial-math.js",
  "./assets/js/sales-invoices.js",
  "./assets/js/vehicle-treasury.js",
  "./assets/js/payroll.js",
  "./assets/js/sea-vibe-payroll.js",
  "./assets/js/sea-vibe-trip-pdf.js",
  "./assets/js/sea-vibe-trip-expenses.js",
  "./assets/js/sea-vibe-trip-summary.js",
  "./assets/images/sea-vibe-report-logo.webp",
  "./assets/js/sea-vibe.js",
  "./assets/js/attachment-upload.js",
  "./assets/js/sales-invoices-service.js",
  "./assets/js/vehicle-treasury-service.js",
  "./assets/js/payroll-service.js",
  "./assets/js/payroll-history-service.js",
  "./assets/js/payroll-reports-service.js",
  "./assets/js/payroll-history-ui.js",
  "./assets/js/sea-vibe-payroll-service.js",
  "./assets/js/sea-vibe-service.js",
  "./assets/js/installations-service-contract.js",
  "./assets/js/app.js",
  "./assets/css/contracts-workspace.css",
  "./assets/js/contracts-core.mjs",
  "./assets/js/contracts-calendar.mjs",
  "./assets/js/contracts-workspace.mjs",
  "./assets/js/sales-reports.js",
  "./assets/js/customer-excel-actions-hotfix.js",
  "./assets/js/notification-center.js",
  "./assets/js/installations-module.js",
  "./assets/js/appointment-contact-data.js",
  "./assets/js/appointment-historical-import.js",
  "./assets/js/installation-scheduling.js",
  "./assets/js/installation-execution.js",
  "./assets/js/installation-completion.js",
  "./assets/js/installation-operations-reports.js",
  "./assets/js/installation-dashboard-settings.js",
  "./assets/js/installation-settings-management.js",
  "./assets/js/mobile.js",
  "./assets/js/pwa.js"
];

const OPTIONAL_APP_SHELL = [
  "./assets/js/activity-service.js",
  "./assets/js/backup-service.js",
  "./assets/js/backup-crypto.mjs",
  "./assets/js/customer-excel-center.js",
  "./assets/js/customer360-engine.js",
  "./assets/js/customer360-export.js",
  "./assets/js/daily-activity-service.js",
  "./assets/js/daily-alerts-service.js",
  "./assets/js/daily-operations-service.js",
  "./assets/js/employee-report-settings-service.js",
  "./assets/js/daily-performance-service.js",
  "./assets/js/daily-suggestions-service.js",
  "./assets/js/whatsapp-template-service.js",
  "./assets/js/diagnostics-engine.js",
  "./assets/js/diagnostics-service.js",
  "./assets/js/export-center.js",
  "./assets/js/health-alerts-engine.js",
  "./assets/js/native.js",
  "./assets/js/performance-monitor.js",
  "./assets/js/reports-engine.js",
  "./assets/js/representative-excel-center.js",
  "./assets/js/supabase-config.js",
  "./assets/js/system-health-service.js",
  "./assets/js/system-settings-service.js",
  "./assets/js/users-service.js",
  "./assets/images/android-chrome-192x192.png",
  "./assets/images/android-chrome-512x512.png",
  "./assets/images/apple-touch-icon.png",
  "./assets/images/favicon.ico",
  "./assets/images/favicon-16x16.png",
  "./assets/images/favicon-32x32.png",
  "./assets/images/maskable-icon-192x192.png",
  "./assets/images/maskable-icon-512x512.png",
  "./assets/images/icon-64x64.png",
  "./assets/images/icon-72x72.png",
  "./assets/images/icon-96x96.png",
  "./assets/images/icon-128x128.png",
  "./assets/images/icon-144x144.png",
  "./assets/images/icon-152x152.png",
  "./assets/images/icon-180x180.png",
  "./assets/images/icon-192x192.png",
  "./assets/images/icon-256x256.png",
  "./assets/images/icon-384x384.png",
  "./assets/images/icon-512x512.png",
  "./assets/images/icon-1024x1024.png",
  "./assets/images/favicon-48x48.png",
  "./assets/images/petatoe-app-icon.svg",
  "./assets/images/pwa-splash-landscape.png",
  "./assets/images/pwa-splash-portrait.png",
  "./assets/images/kyum-header-logo.png"
];

const VENDOR_URLS = [
  "https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2",
  "https://cdn.jsdelivr.net/npm/xlsx@0.18.5/dist/xlsx.full.min.js",
  "https://cdn.jsdelivr.net/npm/html2canvas@1.4.1/dist/html2canvas.min.js",
  "https://cdn.jsdelivr.net/npm/jspdf@2.5.1/dist/jspdf.umd.min.js"
];

function isDynamicOrSensitive(url) {
  const host = url.hostname.toLowerCase();
  const path = url.pathname.toLowerCase();
  return host.includes("supabase") ||
    path.includes("/rest/v1/") ||
    path.includes("/auth/v1/") ||
    path.includes("/functions/v1/") ||
    path.includes("/api/");
}

function isStaticAsset(request, url) {
  return request.destination === "style" ||
    request.destination === "script" ||
    request.destination === "image" ||
    request.destination === "font" ||
    /\.(?:css|js|png|jpg|jpeg|webp|svg|ico|woff2?)$/i.test(url.pathname);
}

function isApprovedVendor(url) {
  return url.hostname === "cdn.jsdelivr.net" ||
    url.hostname === "fonts.googleapis.com" ||
    url.hostname === "fonts.gstatic.com";
}

async function cacheIndividually(cacheName, urls, { required = false } = {}) {
  const cache = await caches.open(cacheName);
  const results = await Promise.allSettled(urls.map(async assetUrl => {
    const request = new Request(new URL(assetUrl, self.registration.scope).href, { cache: "reload" });
    const response = await fetch(request);
    if (!response || (!response.ok && response.type !== "opaque")) {
      throw new Error(`Unable to cache ${assetUrl}`);
    }
    await cache.put(request, response);
  }));

  if (required) {
    const failed = results
      .map((result, index) => ({ result, assetUrl: urls[index] }))
      .filter(item => item.result.status === "rejected");
    if (failed.length) {
      throw new Error(`Core app shell cache failed: ${failed.map(item => item.assetUrl).join(", ")}`);
    }
  }
}

async function matchIgnoringVersion(request, cacheName) {
  const cache = await caches.open(cacheName);
  return cache.match(request, { ignoreSearch: true });
}

async function cacheFirstSameOrigin(request) {
  const requestUrl = new URL(request.url);
  const shellCache = await caches.open(APP_SHELL_CACHE);
  const runtimeCache = await caches.open(RUNTIME_CACHE);
  // The current-version App Shell is cached with canonical, unversioned URLs.
  // Versioned index requests must be able to reuse those same current-shell assets
  // during the first controlled offline boot, before Runtime Cache is warmed.
  const cached = await shellCache.match(request) ||
    await runtimeCache.match(request) ||
    await matchIgnoringVersion(request, APP_SHELL_CACHE) ||
    await matchIgnoringVersion(request, RUNTIME_CACHE);

  const networkPromise = fetch(request, { cache: requestUrl.search ? "reload" : "default" }).then(async response => {
    if (response && response.ok) {
      const cache = await caches.open(RUNTIME_CACHE);
      await cache.put(request, response.clone());
    }
    return response;
  });

  if (cached) {
    networkPromise.catch(() => undefined);
    return cached;
  }

  return networkPromise;
}

async function cacheFirstVendor(request) {
  const cache = await caches.open(VENDOR_CACHE);
  const cached = await cache.match(request, { ignoreSearch: true });
  if (cached) return cached;

  const response = await fetch(request);
  if (response && (response.ok || response.type === "opaque")) {
    await cache.put(request, response.clone());
  }
  return response;
}

self.addEventListener("install", event => {
  event.waitUntil((async () => {
    await cacheIndividually(APP_SHELL_CACHE, CORE_APP_SHELL, { required: true });
    await Promise.all([
      cacheIndividually(APP_SHELL_CACHE, OPTIONAL_APP_SHELL),
      cacheIndividually(VENDOR_CACHE, VENDOR_URLS)
    ]);
    await self.skipWaiting();
  })());
});

self.addEventListener("activate", event => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    await Promise.all(keys
      .filter(key => key.startsWith("petatoe-pwa-") && !key.startsWith(CACHE_VERSION))
      .map(key => caches.delete(key)));
    await self.clients.claim();
  })());
});

self.addEventListener("fetch", event => {
  const request = event.request;
  if (request.method !== "GET") return;

  const url = new URL(request.url);

  if (url.origin === self.location.origin && url.pathname.endsWith("/version.json")) {
    event.respondWith(fetch(request, { cache: "no-store" }).catch(() => matchIgnoringVersion(request, APP_SHELL_CACHE)));
    return;
  }

  if (isDynamicOrSensitive(url) && !isApprovedVendor(url)) return;

  if (request.mode === "navigate") {
    event.respondWith((async () => {
      try {
        const response = await fetch(request);
        if (response && response.ok) {
          const cache = await caches.open(RUNTIME_CACHE);
          await cache.put(request, response.clone());
        }
        return response;
      } catch (_) {
        return (await matchIgnoringVersion(request, RUNTIME_CACHE)) ||
          (await matchIgnoringVersion(new Request("./index.html"), APP_SHELL_CACHE)) ||
          (await matchIgnoringVersion(new Request(OFFLINE_URL), APP_SHELL_CACHE));
      }
    })());
    return;
  }

  // The updater itself must use the current release while online, without falling back to an older cached runtime.
  if (url.origin === self.location.origin && /\/assets\/js\/pwa\.js$/.test(url.pathname)) {
    event.respondWith((async()=>{
      try {const response=await fetch(request,{cache:"reload"});if(response.ok){const cache=await caches.open(RUNTIME_CACHE);await cache.put(request,response.clone());return response;}}catch(_){}
      return (await (await caches.open(RUNTIME_CACHE)).match(request)) ||
        (["18.56.279-OVERSIGHT","18.56.278-INVOICEDETAIL","18.56.277-LEDGERMATCH","18.56.276-OPENINGCREDIT","18.56.275-CONTRACTCOLLECTION","18.56.274-CONTRACTDETAIL","18.56.273-CONTRACTVALUE","18.56.272-LATINDIGITS","18.56.271-CONTRACTRECON","18.56.270-CONTRACTRECON","18.56.269-ISSUEROUTE","18.56.268-RECEIPTS","18.56.267-DEFERREDATT","18.56.266-ADDRESS","18.56.265-PAYMETHOD","18.56.264-CONFIRMHOLD","18.56.263-P10LOCALBAL","18.56.262-P10PERM","18.56.261-P10DETAIL","18.56.260-P10RECURRENCE","18.56.259-PM01ADMIN","18.56.258-BI04B4FIX","18.56.257-BI04B4","18.56.256-BIFINAL","18.56.255-BI08","18.56.254-BI07","18.56.253-BI06","18.56.252-BI04B2","18.56.251-BI04B","18.56.250-BI05A","18.56.249-BI04A","18.56.248-BI03C4","18.56.247-BI03C3","18.56.246-CF06","18.56.245-CF04","18.56.244-CF","18.56.243-PWA","18.56.206-P10","18.56.207-P09","18.56.211-P09","18.56.210-P09","18.56.209-P09","18.56.208-P09"].includes(url.searchParams.get("v")) ? await matchIgnoringVersion(request,APP_SHELL_CACHE) : undefined) ||
        new Response("",{status:503,statusText:"Current updater unavailable"});
    })());
    return;
  }
  // Financial dispatch UI must not use an older cached script while online.
  if (url.origin === self.location.origin && /\/assets\/(?:js\/(?:sync-engine|installations-service|installations-service-contract|installation-completion|financial-math|daftra-invoice-workspace|daftra-foundation|sales-invoices|sales-invoices-service|payroll-service|sea-vibe-service)\.js|css\/(?:daftra-invoice-workspace|installation-completion)\.css)$/.test(url.pathname)) {
    event.respondWith((async()=>{
      try { const response=await fetch(request,{cache:"reload"}); if(response.ok){const cache=await caches.open(RUNTIME_CACHE);await cache.put(request,response.clone());return response;} }
      catch(_){}
      return (await (await caches.open(RUNTIME_CACHE)).match(request)) ||
        (["18.56.211-P09","18.56.210-P09","18.56.209-P09","18.56.208-P09","18.56.207-P09","18.56.195-P10","P0931","P0930R4","P0922-R2","P0924-DELTA","P0924B","P0924C","P0925B","P0925D","P0926F","P0927C","P0927C1-NOTE","P0927C2A","P0927C2B","P0927C2C","P0928-V4","P0928B","P0928C","P0928D","P0929A","P0929B","P0929B1","P0929B2","P0929C"].includes(url.searchParams.get("v")) ? await matchIgnoringVersion(request,APP_SHELL_CACHE) : undefined) ||
        new Response("",{status:503,statusText:"Current financial UI unavailable"});
    })());
    return;
  }
  if (url.origin === self.location.origin && isStaticAsset(request, url)) {
    event.respondWith(cacheFirstSameOrigin(request).catch(() => new Response("", { status: 504, statusText: "Offline asset unavailable" })));
    return;
  }

  if (isApprovedVendor(url) && (request.destination === "script" || request.destination === "style" || request.destination === "font")) {
    event.respondWith(cacheFirstVendor(request));
  }
});

self.addEventListener("message", event => {
  if (event.data?.type === "SKIP_WAITING") self.skipWaiting();
});

// Phase M15.12.2 — Web Push / External Notifications
self.addEventListener("push", event => {
  event.waitUntil((async () => {
    let payload = {};
    try { payload = event.data ? event.data.json() : {}; } catch (_) { payload = { body: event.data?.text?.() || "" }; }
    const title = payload.title || "PETATOE";
    await self.registration.showNotification(title, {
      body: payload.body || "لديك إشعار جديد.",
      icon: payload.icon || "./assets/images/android-chrome-192x192.png",
      badge: payload.badge || "./assets/images/favicon-48x48.png",
      tag: payload.tag || undefined,
      renotify: false,
      data: payload.data || {},
    });
  })());
});

self.addEventListener("notificationclick", event => {
  event.notification.close();
  event.waitUntil((async () => {
    const data = event.notification.data || {};
    const targetUrl = new URL("./", self.registration.scope);
    if (data.targetView) targetUrl.searchParams.set("notificationView", data.targetView);
    if (data.notificationId) targetUrl.searchParams.set("notificationId", data.notificationId);
    if (data.requestId) targetUrl.searchParams.set("requestId", data.requestId);
    if (data.visitId) targetUrl.searchParams.set("visitId", data.visitId);

    const windows = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
    const existing = windows.find(client => new URL(client.url).origin === targetUrl.origin);
    if (existing) {
      existing.postMessage({ type: "OPEN_NOTIFICATION_TARGET", targetView: data.targetView || "", notificationId: data.notificationId || "", requestId: data.requestId || "", visitId: data.visitId || "" });
      return existing.focus();
    }
    return self.clients.openWindow(targetUrl.href);
  })());
});
