(function () {
  "use strict";
  const state = { session: null, user: null, profile: null, initialized: false, offline: false };
  const el = () => ({
    overlay: document.getElementById("authLoadingOverlay"), loginView: document.getElementById("loginView"),
    appView: document.getElementById("appView"), loginForm: document.getElementById("loginForm"),
    email: document.getElementById("loginEmail"), password: document.getElementById("loginPassword"),
    submit: document.getElementById("loginSubmitBtn"), message: document.getElementById("loginMessage"),
    logout: document.getElementById("logoutBtn"), userName: document.getElementById("currentUserName"),
    userMeta: document.getElementById("currentUserMeta")
  });

  function message(text = "", type = "error") {
    const node = el().message; if (!node) return;
    node.textContent = text; node.className = text ? `auth-message ${type}` : "auth-message hidden";
  }
  function loading(on) { const button = el().submit; if (!button) return; button.disabled = on; button.textContent = on ? window.PetatoeLocalization.t("auth.login.signingIn") : window.PetatoeLocalization.t("auth.login.submit"); }
  function showLogin(text = "") { const e = el(); e.overlay?.classList.add("hidden"); e.loginView?.classList.remove("hidden"); e.appView?.classList.add("hidden"); if (text) message(text); }
  function showApp() { const e = el(); e.overlay?.classList.add("hidden"); e.loginView?.classList.add("hidden"); e.appView?.classList.remove("hidden"); }

  function isDenied(error) {
    return error?.sessionDenied === true || [401,403].includes(Number(error?.status)) ||
      ["PGRST116","refresh_token_not_found","refresh_token_already_used","session_not_found","bad_jwt","user_not_found","user_banned"].includes(error?.code) ||
      error?.name === "AuthSessionMissingError";
  }
  function isTransportFailure(error) {
    if (!error || isDenied(error)) return false;
    if (error.transportFailure === true) return true;
    const status = Number(error.status);
    if (Number.isFinite(status) && status >= 400 && ![502,503,504].includes(status)) return false;
    return error.name === "AuthRetryableFetchError" || status === 0 ||
      /failed to fetch|fetch failed|networkerror|network request failed|network error|load failed|econnreset|enotfound/i.test(String(error.message || ""));
  }
  function denied(message) { const error = new Error(message); error.sessionDenied = true; return error; }
  function clearIdentity(forget = false, userId = null) {
    const store = window.KYUMOfflineSessionStore;
    const id = userId || state.user?.id || store?.currentUserId?.();
    state.session = null; state.user = null; state.profile = null; state.offline = false;
    window.CustomerPermissions?.reset?.();
    if (forget) {
      store?.clearUser?.(id);
      localStorage.removeItem("kyum-customer-management-auth");
    }
  }
  function rejectOnline(error, userId = null) {
    clearIdentity(isDenied(error), userId);
    showLogin(error instanceof Error ? error.message : String(error?.message || window.PetatoeLocalization.t("auth.error.sessionVerify")));
  }
  async function loadProfileOnline(userId) {
    const baseColumns = "id, full_name, email, role, representative_id, is_active, must_change_password, last_login_at";
    let { data, error, status } = await window.customerSupabase.from("user_profiles")
      .select(`${baseColumns}, default_language`)
      .eq("id", userId).single();

    // Schema-safe recovery: P5.13.4 may be deployed before its migration is applied.
    // In that case, keep login available and fall back to Arabic until the column exists.
    if (error && /default_language.*does not exist|column .*default_language/i.test(String(error.message || ""))) {
      const fallback = await window.customerSupabase.from("user_profiles")
        .select(baseColumns)
        .eq("id", userId).single();
      data = fallback.data ? { ...fallback.data, default_language: "ar" } : fallback.data;
      error = fallback.error; status = fallback.status;
    }

    if (error) {
      const original = { ...error, status: status ?? error.status, name: error.name, message: error.message };
      const failure = new Error(window.PetatoeLocalization.t("auth.error.profileLoad", { error: error.message }));
      failure.sessionDenied = isDenied(original);
      failure.transportFailure = isTransportFailure(original);
      throw failure;
    }
    if (!data?.is_active || data.id !== userId) throw denied(window.PetatoeLocalization.t("auth.error.inactive"));
    return data;
  }

  function applyIdentity(session, profile, offline, options = {}) {
    state.session = session; state.user = session.user; state.profile = profile; state.offline = Boolean(offline);
    const e = el();
    const roleLabel = window.CustomerPermissions?.roleLabels?.[profile.role] || profile.role;
    if (e.userName) e.userName.textContent = profile.full_name || session.user.email || window.PetatoeLocalization.t("auth.common.user");
    if (e.userMeta) e.userMeta.textContent = `${roleLabel} · ${session.user.email || ""}`;
    const avatar = document.querySelector(".avatar");
    if (avatar) avatar.textContent = (profile.full_name || session.user.email || window.PetatoeLocalization.t("auth.common.userInitial")).trim().charAt(0).toUpperCase();
    window.CustomerPermissions?.apply(profile);
    const preferredLanguage = profile?.default_language === "en" ? "en" : "ar";
    const preserveStoredLanguage = options.preserveStoredLanguage === true;
    if (window.PetatoeLocalization?.applyPreferredLanguage) {
      window.PetatoeLocalization.applyPreferredLanguage(preferredLanguage, { preserveStored: preserveStoredLanguage });
    } else if (!preserveStoredLanguage || !window.PetatoeLocalization?.hasStoredLanguagePreference?.()) {
      if (window.PetatoeLocalization?.getLanguage?.() !== preferredLanguage) window.PetatoeLocalization?.setLanguage?.(preferredLanguage);
      else window.PetatoeLocalization?.applyStatic?.(document);
    } else {
      window.PetatoeLocalization?.applyStatic?.(document);
    }
  }

  async function activate(session, options = {}) {
    if (!session?.user?.id) throw denied(window.PetatoeLocalization.t("auth.error.sessionVerify"));
    const offline = Boolean(options.offline);
    const store = window.KYUMOfflineSessionStore;
    const profile = offline ? store?.loadProfile(session.user.id) : await loadProfileOnline(session.user.id);
    if (!profile) throw denied(window.PetatoeLocalization.t("auth.error.offlineSessionMissing"));
    if (profile.id !== session.user.id || profile.is_active !== true) throw denied(window.PetatoeLocalization.t("auth.error.inactive"));
    if (!offline) store?.saveProfile(profile, session.user);
    applyIdentity(session, profile, offline, options);
    await window.CustomerPermissions?.loadCurrentPermissions?.({ offline });
    if (window.PermissionEngine?.refresh) {
      window.PermissionEngine.refresh({ validateCurrentView: false });
    } else {
      window.CustomerPermissions?.applyScreenVisibility?.();
      window.CustomerPermissions?.applyActionVisibility?.();
    }
    showApp();
    window.dispatchEvent(new CustomEvent("customer-auth-ready", { detail: { session, user: session.user, profile, offline } }));
  }

  async function offlineBootstrap(reason = "") {
    const session = window.KYUMOfflineSessionStore?.readAuthSession?.();
    if (!session?.user) {
      clearIdentity(false); showLogin(reason || window.PetatoeLocalization.t("auth.error.offlineSessionNone"));
      return false;
    }
    try { await activate(session, { offline: true, preserveStoredLanguage: true }); return true; }
    catch (error) { rejectOnline(error, session.user.id); return false; }
  }

  async function initialize() {
    let userId = null;
    try {
      if (navigator.onLine === false) { await offlineBootstrap(); return; }
      if (!window.customerSupabaseStatus?.configured || !window.customerSupabase) {
        throw new Error(window.customerSupabaseStatus?.reason || window.PetatoeLocalization.t("auth.error.supabaseNotReady"));
      }
      const { data, error } = await window.customerSupabase.auth.getSession();
      if (error) throw error;
      userId = data.session?.user?.id || null;
      if (data.session) await activate(data.session, { preserveStoredLanguage: true });
      else { clearIdentity(true); showLogin(); }
    } catch (error) {
      if (isTransportFailure(error)) {
        const opened = await offlineBootstrap();
        if (!opened) rejectOnline(error, userId);
      } else rejectOnline(error, userId);
    } finally { state.initialized = true; }
  }

  let revalidating = false;
  async function revalidateOfflineSession() {
    if (!state.offline || !state.user?.id || navigator.onLine === false || revalidating || !window.customerSupabase) return;
    const userId = state.user.id;
    revalidating = true;
    try {
      const { data, error } = await window.customerSupabase.auth.getSession();
      if (error) throw error;
      if (!state.offline || state.user?.id !== userId) return;
      if (data.session?.user?.id !== userId) throw denied(window.PetatoeLocalization.t("auth.error.sessionVerify"));
      await activate(data.session, { preserveStoredLanguage: true });
    } catch (error) {
      if (state.user?.id === userId && !isTransportFailure(error)) rejectOnline(error, userId);
    } finally { revalidating = false; }
  }

  async function signIn(email, password) {
    message(""); loading(true);
    try {
      if (navigator.onLine === false) throw new Error(window.PetatoeLocalization.t("auth.error.offlineNewLogin"));
      if (!window.customerSupabase) throw new Error(window.customerSupabaseStatus?.reason || window.PetatoeLocalization.t("auth.error.supabaseNotReady"));
      const { data, error } = await window.customerSupabase.auth.signInWithPassword({ email: email.trim(), password });
      if (error) throw error;
      try { await activate(data.session); }
      catch (error) { rejectOnline(error, data.session?.user?.id); throw error; }
    } catch (error) {
      const text = error?.message === "Invalid login credentials" ? window.PetatoeLocalization.t("auth.error.invalidCredentials") : (error instanceof Error ? error.message : window.PetatoeLocalization.t("auth.error.loginFailed"));
      message(text);
    } finally { loading(false); }
  }

  async function signOut() {
    const userId = state.user?.id;
    try { if (navigator.onLine !== false) await window.customerSupabase?.auth.signOut(); }
    finally {
      // Explicit logout invalidates offline bootstrap credentials for this device.
      clearIdentity(true, userId);
      showLogin(); message(window.PetatoeLocalization.t("auth.logout.success"), "success");
    }
  }

  document.addEventListener("DOMContentLoaded", () => {
    const e = el();
    e.loginForm?.addEventListener("submit", event => { event.preventDefault(); signIn(e.email.value, e.password.value); });
    e.logout?.addEventListener("click", event => { event.preventDefault(); signOut(); });
    initialize();
    window.addEventListener("online", revalidateOfflineSession);
    window.customerSupabase?.auth.onAuthStateChange(async (event, session) => {
      if (event === "SIGNED_OUT") { clearIdentity(true); showLogin(); return; }
      if (event === "TOKEN_REFRESHED" && session) { state.session = session; state.user = session.user || state.user; return; }
      if (["SIGNED_IN", "USER_UPDATED"].includes(event) && session) {
        const sameUserAlreadyActive = Boolean(state.profile && state.user?.id === session.user?.id && event === "SIGNED_IN");
        if (sameUserAlreadyActive) { state.session = session; state.user = session.user; return; }
        try { await activate(session); }
        catch (error) { rejectOnline(error, session.user?.id); }
      }
    });
  });
  window.CustomerAuth = { getState: () => ({ ...state }), signIn, signOut, offlineBootstrap };
})();
