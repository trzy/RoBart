"""Two real WebRTC peers. Simulate only the WKWebView native message handler."""
from pathlib import Path
from playwright.sync_api import sync_playwright

url = (Path(__file__).resolve().parents[1] / "docs/teleop/RoBartLAN.html").as_uri()
with sync_playwright() as p:
    browser = p.chromium.launch()
    pilot = browser.new_page(viewport={"width":360,"height":760})
    phone = browser.new_page()
    phone.add_init_script("""window.received=[];
        window.webkit={messageHandlers:{robart:{postMessage:m=>received.push(m)}}}""")
    for page in (pilot,phone):
        page.set_default_timeout(8000)
        page.goto(url)
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    pilot.click("#pair")
    for src,dst in [(pilot,phone),(phone,pilot)]:
        src.wait_for_function("document.querySelector('#out').value.length>0")
        dst.fill("#input",src.input_value("#out"))
        dst.click("#apply")
    phone.wait_for_function("received.includes('ready')")
    pilot.bring_to_front()
    def frame(token):
        assert phone.evaluate("""token=>pushFrame(token,document.createElement('canvas')
            .toDataURL('image/jpeg').split(',')[1])""", token)
    def expect(msg):
        phone.wait_for_function("msg=>received.includes(msg)",arg=msg)
    frame("a")
    expect("a|idle")
    area=pilot.locator('[data-dir=forward]').bounding_box()
    pilot.mouse.move(area["x"]+10,area["y"]+10)
    pilot.mouse.down()
    frame("b")
    expect("b|forward")
    pilot.mouse.up()
    expect("idle")
    frame("c")
    expect("c|idle")
    pilot.wait_for_function("document.querySelector('[data-dir]').disabled")
    pilot.click("#stop")
    expect("stop")
    print("PASS: SDP, WebRTC, JPEG, hold/release, stale image, stop", phone.evaluate("received"))
    browser.close()
