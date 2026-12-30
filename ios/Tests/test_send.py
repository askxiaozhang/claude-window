"""Exercise the bundled and browser composers offline using fake frames and POSTs."""
from pathlib import Path
from playwright.sync_api import sync_playwright

WEB = Path(__file__).resolve().parents[2] / "server/mobile"


def verify(browser, full):
    page = browser.new_page(viewport={"width": 393, "height": 852}, has_touch=True)
    page.set_default_timeout(5000)
    page.route("**/*", lambda route: route.abort())
    html = (WEB / "index.html").read_text().replace('<script src="app.js"></script>', '')
    page.set_content(html.replace('<link rel="stylesheet" href="style.css">', ''))
    page.add_style_tag(path=WEB / "style.css")
    page.evaluate("""full => {
      window.pvFullWindow = full;
      const canvas = document.createElement('canvas');
      canvas.width = 800; canvas.height = 900;
      const img = Uint8Array.from(atob(canvas.toDataURL().split(',')[1]), c=>c.charCodeAt(0));
      window.posts = [];
      window.chatID = 'a'.repeat(24);
      window.statusCode = 204;
      window.fetch = async (path, opts) => {
        if (path === 'frame') return new Response(img, {headers:{
            'Content-Type':'image/png','X-PV-ID':'1','X-PV-Thread':chatID,'ETag':'"test"'}});
        if (path !== 'input' || opts.method !== 'POST') throw Error('blocked');
        posts.push(JSON.parse(opts.body));
        await new Promise(r=>setTimeout(r,120));
        if (!statusCode) throw Error('offline');
        return new Response(null, {status:statusCode});
      };
    }""", full)
    page.add_script_tag(path=WEB / "app.js")
    page.wait_for_function("!document.querySelector('#screen').hidden && !draft.disabled")
    draft = page.locator("#draft")
    send = page.locator("#type")
    draft.fill("继续")
    draft.dispatch_event("compositionstart")
    assert send.is_disabled()
    draft.dispatch_event("compositionend")
    send.evaluate("b=>{ b.click(); b.click() }")
    page.wait_for_function("!draft.readOnly && !draft.value")
    assert page.evaluate("posts") == [dict(action="reply", id=1, size=[800,900],
                                            thread="a"*24, text="继续")]
    for code in (409, 0):
        page.evaluate("n=>window.statusCode=n", code)
        draft.fill("保留草稿")
        send.tap()
        page.wait_for_function("!draft.readOnly && !document.querySelector('#hint').hidden")
        assert draft.input_value() == "保留草稿"
    page.evaluate("window.chatID='b'.repeat(24)")
    page.wait_for_function("thread===chatID")
    assert not draft.input_value() and send.is_disabled()
    page.evaluate("window.chatID='a'.repeat(24)")
    page.wait_for_function("thread===chatID")
    assert draft.input_value() == "保留草稿"
    assert page.evaluate("posts.map(p=>p.action)") == ["reply"] * 3
    page.close()


if __name__ == "__main__":
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        for full in (False, True):
            verify(browser, full)
        browser.close()
    print("Browser and full-window one-tap tests passed")
