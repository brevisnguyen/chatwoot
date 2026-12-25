const widgetUrl =
  'https://chat.example.com/widget?website_token=abc&cw_conversation=reset';

describe('staleBuildReload', () => {
  let helper;
  let replace;
  const originalLocation = window.location;

  beforeEach(async () => {
    vi.resetModules();
    window.sessionStorage.clear();
    replace = vi.fn();
    delete window.location;
    window.location = { href: widgetUrl, replace };
    window.authToken = 'session-token';
    helper = await import('../staleBuildReload');
  });

  afterEach(() => {
    window.location = originalLocation;
    delete window.authToken;
    vi.restoreAllMocks();
  });

  it('reloads and reports that a reload is underway', () => {
    expect(helper.reloadForStaleBuild()).toBe(true);
    expect(replace).toHaveBeenCalledTimes(1);
    expect(helper.isReloadingForStaleBuild()).toBe(true);
  });

  it('reloads with the current session token inside an iframe', () => {
    vi.spyOn(window, 'top', 'get').mockReturnValue({});

    helper.reloadForStaleBuild();

    const url = new URL(replace.mock.calls[0][0]);
    expect(url.searchParams.get('cw_conversation')).toBe('session-token');
    expect(url.searchParams.get('website_token')).toBe('abc');
  });

  it('keeps the url unchanged on a top level page', () => {
    helper.reloadForStaleBuild();

    expect(replace).toHaveBeenCalledWith(widgetUrl);
  });

  it('does not reload again within the cooldown', () => {
    window.sessionStorage.setItem(
      'cw_stale_build_reload_at',
      String(Date.now() - 5000)
    );

    expect(helper.reloadForStaleBuild()).toBe(false);
    expect(replace).not.toHaveBeenCalled();
    expect(helper.isReloadingForStaleBuild()).toBe(false);
  });

  it('reloads again once the cooldown has passed', () => {
    window.sessionStorage.setItem(
      'cw_stale_build_reload_at',
      String(Date.now() - 60 * 1000)
    );

    expect(helper.reloadForStaleBuild()).toBe(true);
  });

  it('does not reload when session storage is blocked', () => {
    vi.spyOn(Storage.prototype, 'getItem').mockImplementation(() => {
      throw new DOMException('blocked', 'SecurityError');
    });

    expect(helper.reloadForStaleBuild()).toBe(false);
    expect(replace).not.toHaveBeenCalled();
  });
});
