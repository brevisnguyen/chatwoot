// A widget page opened before a deploy can reference lazy chunks the new
// build removed. Reloading picks up the current build instead of failing.
const LAST_RELOAD_KEY = 'cw_stale_build_reload_at';
// A chunk that is still missing right after a reload is not a stale page:
// let the caller report the error instead of reloading in a loop.
const RELOAD_COOLDOWN_MS = 30 * 1000;

let isReloading = false;

// Safari throws on sessionStorage access inside a third-party iframe when
// cookies are blocked; without it the loop guard cannot work, so skip reloading.
const readLastReloadAt = () => {
  try {
    return Number(window.sessionStorage.getItem(LAST_RELOAD_KEY)) || 0;
  } catch (error) {
    return null;
  }
};

const markReload = () => {
  try {
    window.sessionStorage.setItem(LAST_RELOAD_KEY, String(Date.now()));
    return true;
  } catch (error) {
    return false;
  }
};

// An embedded widget may not get its session cookie (cross-site iframe), and
// its src can carry the reset sentinel, so pass the current session token.
const reloadUrl = () => {
  const url = new URL(window.location.href);
  if (window.self !== window.top && window.authToken) {
    url.searchParams.set('cw_conversation', window.authToken);
  }
  return url.toString();
};

export const reloadForStaleBuild = () => {
  if (isReloading) return true;

  const lastReloadAt = readLastReloadAt();
  if (lastReloadAt === null) return false;
  if (Date.now() - lastReloadAt < RELOAD_COOLDOWN_MS) return false;
  if (!markReload()) return false;

  isReloading = true;
  window.location.replace(reloadUrl());
  return true;
};

export const isReloadingForStaleBuild = () => isReloading;
