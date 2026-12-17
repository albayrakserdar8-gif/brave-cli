import XCTest
import WebKit
@testable import brave

final class PageTests: XCTestCase {
    @MainActor
    func testPageHooks() async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        view.loadHTMLString("<button>Test</button><textarea></textarea>", baseURL: URL(string: "https://example.test/"))
        for _ in 0..<100 where view.isLoading { try await Task.sleep(nanoseconds: 20_000_000) }
        _ = try await view.evaluateJavaScript("""
        window.sent = 0;
        XMLHttpRequest.prototype.send = function(){sent++};
        document.hasFocus = () => false;
        \(PageAgent.mainSource);
        \(PageAgent.source);
        """)
        let results = try await view.callAsyncJavaScript("""
        const m = window.__smcpM;
        m.setRoutes([{k:'lag',p:'*',ms:40}]);
        const x = new XMLHttpRequest();
        x.open('GET','https://example.test/abort');x.send();x.abort();
        const y = new XMLHttpRequest();
        y.open('GET','https://example.test/old');y.send();
        y.open('GET','https://example.test/new');y.send();
        let rejected=false;
        try{y.send()}catch(e){rejected=e.name==='InvalidStateError'}
        await new Promise(r=>setTimeout(r,120));
        const light=()=>matchMedia('(prefers-color-scheme: light)').matches, before=light();
        m.setMedia({f:{scheme:before?'dark':'light'},t:10000});
        const changed=light()!==before;
        dispatchEvent(new Event('pagehide'));
        // Trusted input: tin measures and watches, tout reports; an in-page event is not trusted.
        const call=a=>JSON.parse(__smcp.call({h:'',action:'click',...a}));
        const info=call({op:'tin',selector:'button'}).v;
        document.querySelector('button').dispatchEvent(new MouseEvent('pointerdown',{bubbles:true}));
        const seen=call({op:'tout'}).v, again=call({op:'tout'}).v;
        const field=call({op:'tin',action:'fill',selector:'textarea'}).v;
        call({op:'tout'});
        const date=document.createElement('input');
        date.type='date';document.body.append(date);
        let inserts=0, changes=0;
        document.execCommand=()=>{inserts++;return false};
        date.onchange=()=>changes++;
        call({op:'act',action:'fill',selector:'input',text:'2026-12-17'});
        return [date.value==='2026-12-17',changes===1,inserts===0,sent===1,rejected,changed,light()===before,info.x>0&&info.y>0&&/button/.test(info.d),!info.tx,
                seen.hit===0,again.nw===1,field.tx===1];
        """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(results as? [Bool], Array(repeating: true, count: 12))
    }
}
