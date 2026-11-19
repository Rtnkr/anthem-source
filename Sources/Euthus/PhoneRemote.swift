import AppKit
import SwiftUI

// MARK: - What the phone remote reads

extension AppState {
    func remoteData(_ path: String, _ query: [String: String]) -> [String: Any]? {
        switch path {
        case "/api/library":
            let key = ServicePlan.key(planDate)
            return ["planDate": planDate.formatted(date: .complete, time: .omitted), "planName": library.planNames[key] ?? "",
                    "plan": plan.map { ["id": $0.id.uuidString, "kind": $0.kind.rawValue, "title": $0.title] },
                    "songs": library.songs.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                        .map { ["id": $0.id.uuidString, "title": $0.title, "author": $0.author] },
                    "decks": library.decks.map { ["id": $0.id.uuidString, "title": $0.title, "count": $0.slides.count] },
                    "translations": translations.map(\.id), "translation": selectedID]
        case "/api/slides":
            let id = query["id"] ?? ""
            let found: (String, [Slide])? = library.songs.first { $0.id.uuidString == id }.map { ($0.title, $0.slides) }
                ?? library.decks.first { $0.id.uuidString == id }.map { ($0.title, $0.slides) }
            guard let (title, slides) = found else { return nil }
            return ["title": title, "slides": slides.enumerated().map { i, s in
                ["i": i, "section": s.section ?? "", "text": s.body.isEmpty ? s.title : s.body]
            }]
        case "/api/chapter":
            guard let tr = translation else { return nil }
            let last = tr.lastVerse(browseBook, browseChapter)
            let verses = last > 0 ? tr.verses(for: VerseRef(book: browseBook, chapter: browseChapter, start: 1, end: last)) : []
            return ["label": "\(Canon.name(browseBook)) \(browseChapter)", "translation": selectedID,
                    "verses": verses.map { ["n": $0.number, "text": $0.text] }]
        default: return nil
        }
    }

    /// The main output as it looks right now (or the verse picked on the phone), half size. Video backgrounds show as
    /// black: a still can't hold the moving picture.
    func remoteScreen(_ which: String) -> Data? {
        let content: LiveContent? = which == "preview" ? preview.map { .verse($0) } : displayed
        var theme = outputTheme("main")
        if theme.background == .video || theme.background == .transparent { theme.background = .solid; theme.color1 = .black }
        let dark = which == "program" && blackout
        let sig = "\(content?.key ?? "none")|\(theme)|\(dark)|\(selectedID)|\(alert ?? "")"
        if let c = PhoneRemote.cache[which], c.sig == sig { return c.data }
        let r = ImageRenderer(content: OutputCanvas(content: content, translation: outputTranslation("main"), theme: theme,
                                                    animated: false, alert: which == "program" ? alert : nil, blackout: dark))
        r.scale = 0.5
        guard let cg = r.cgImage, let jpg = NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.75])
        else { return nil }
        PhoneRemote.cache[which] = (sig, jpg)
        return jpg
    }
}

// MARK: - The phone page

enum PhoneRemote {
    @MainActor static var cache: [String: (sig: String, data: Data)] = [:]

    /// Open http://<this Mac>.local:8080/?key=… on a phone on the same Wi-Fi. Text from the library goes in with
    /// textContent only, never as HTML.
    static let page = #"""
    <!doctype html><html lang="en"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
    <meta name="apple-mobile-web-app-capable" content="yes"><meta name="theme-color" content="#0e0e10">
    <title>Euthus Remote</title><style>
    :root{--bg:#0e0e10;--card:#1b1b1f;--line:#2a2a30;--text:#f2f2f5;--dim:#8d8d96;--accent:#3d7bfd;--red:#e5484d;--sel:#1f3a7a}
    *{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
    body{margin:0;background:var(--bg);color:var(--text);font:16px -apple-system,system-ui,sans-serif;padding-bottom:calc(64px + env(safe-area-inset-bottom))}
    header{position:sticky;top:0;z-index:5;background:var(--bg);padding:10px 14px 8px;padding-top:calc(10px + env(safe-area-inset-top))}
    .top{display:flex;align-items:center;gap:8px;margin-bottom:8px}
    .top b{font-size:17px;flex:1}
    .pill{font:700 12px -apple-system,system-ui;padding:7px 12px;border-radius:99px;background:var(--card);color:var(--dim);border:0}
    .pill.on{background:var(--red);color:#fff}
    .screen{position:relative;aspect-ratio:16/9;border-radius:10px;overflow:hidden;background:#000;border:1px solid var(--line)}
    .screen img{width:100%;height:100%;display:block;object-fit:contain}
    .cap{font-size:12px;color:var(--dim);margin-top:5px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
    .pair{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin:8px 0}
    body.bible header .screen,body.bible header .cap{display:none}
    .bar{display:grid;grid-template-columns:1fr 1.2fr 1.2fr 1fr;gap:8px;margin-top:8px}
    button{font:600 15px -apple-system,system-ui;border:0;border-radius:10px;padding:12px 6px;background:var(--card);color:var(--text)}
    button:active{opacity:.55} button.warn.on{background:#fff;color:#000}
    main{padding:6px 14px 14px}
    input,select{font:16px -apple-system,system-ui;padding:11px 12px;border-radius:10px;border:1px solid var(--line);background:var(--card);color:var(--text);width:100%}
    .row{display:flex;gap:8px;align-items:center;margin:8px 0}
    .row select{width:auto;flex:none}
    h3{font-size:12px;letter-spacing:.06em;text-transform:uppercase;color:var(--dim);margin:16px 2px 6px}
    .list>div{padding:13px 12px;border-radius:10px;background:var(--card);margin-bottom:6px;display:flex;gap:10px;align-items:baseline}
    .list>div:active{opacity:.6} .list small{color:var(--dim);font-size:13px;margin-left:auto}
    .list>div.live{outline:2px solid var(--red)} .list>div.sel{background:var(--sel)}
    .list>div.sec{background:none;padding:14px 2px 2px;font-size:12px;letter-spacing:.06em;text-transform:uppercase;color:var(--dim)}
    .list .n{color:var(--dim);font-size:13px;min-width:22px;text-align:right;flex:none}
    .slide{white-space:pre-line;line-height:1.35}
    .chap{display:flex;align-items:center;gap:8px;margin:8px 0}.chap b{flex:1;text-align:center}.chap button{width:56px}
    .go{position:sticky;bottom:calc(72px + env(safe-area-inset-bottom));margin-top:10px;width:100%;padding:15px;background:var(--accent);font-size:17px;box-shadow:0 6px 20px rgba(0,0,0,.5)}
        nav{position:fixed;left:0;right:0;bottom:0;display:grid;grid-template-columns:repeat(4,1fr);background:#141417;border-top:1px solid var(--line);padding-bottom:env(safe-area-inset-bottom);z-index:6}
    nav button{background:none;border-radius:0;padding:15px 0 13px;color:var(--dim);font-size:14px}
    nav button.on{color:var(--accent)}
    #toast{position:fixed;left:50%;transform:translateX(-50%);bottom:calc(84px + env(safe-area-inset-bottom));background:#333;padding:10px 14px;border-radius:10px;font-size:14px;display:none;z-index:9;max-width:90%}
    .empty{color:var(--dim);padding:20px 4px;text-align:center}
    .back{background:none;color:var(--accent);padding:8px 0;font-size:16px}
    </style></head><body>
    <header>
      <div class="top"><b>Euthus</b><button class="pill" id="air" onclick="act('live')">PREVIEW</button></div>
      <div class="screen"><img id="prog" alt="What the screen shows"></div><div class="cap" id="what">Connecting…</div>
      <div class="bar">
        <button onclick="act('prev')" aria-label="Previous">◀</button>
        <button id="clr" class="warn" onclick="act('toggleclear')">Clear</button>
        <button id="blk" class="warn" onclick="act('black')">Blank</button>
        <button onclick="act('next')" aria-label="Next">▶</button>
      </div>
    </header>
    <main id="view"></main>
    <nav>
      <button data-t="service" onclick="go('service')">Service</button>
      <button data-t="bible" onclick="go('bible')">Bible</button>
      <button data-t="songs" onclick="go('songs')">Songs</button>
      <button data-t="slides" onclick="go('slides')">Slides</button>
    </nav>
    <div id="toast"></div>
    <script>
    window.onerror=(m)=>toast('Remote page error: '+m);window.onunhandledrejection=e=>toast('Remote page error: '+e.reason);
    const K=new URLSearchParams(location.search).get('key')||'';
    const H={'Content-Type':'application/json','X-Euthus-Key':K};
    let S={},L=null,C=null,tab='service',openID=null,openSlides=null,filter='',typing=null;
    try{tab=location.hash.slice(1)||localStorage.getItem('tab')||'service'}catch(e){}
    const $=id=>document.getElementById(id);
    function el(tag,cls,text){const e=document.createElement(tag);if(cls)e.className=cls;if(text!=null)e.textContent=text;return e}
    function toast(t){const e=$('toast');e.textContent=t;e.style.display='block';clearTimeout(e.t);e.t=setTimeout(()=>e.style.display='none',2500)}
    async function api(p){const r=await fetch(p,{headers:H});if(r.status==401)throw 'key';return r.json()}
    async function act(a,v){
      try{const r=await fetch('/api/control',{method:'POST',headers:H,body:JSON.stringify(v==null?{action:a}:{action:a,value:String(v)})});
        const j=await r.json();if(!j.ok)toast(j.error);await status();return j.ok}catch(e){toast('No connection to Euthus');return false}
    }
    function img(which,key){return '/api/screen.jpg?which='+which+'&key='+encodeURIComponent(K)+'&k='+encodeURIComponent(key)}

    async function status(){
      let j;try{j=await api('/api/status')}catch(e){$('what').textContent=e=='key'?'Open this page from the link in Euthus Settings':'No connection';return}
      const was=S;S=j;
      $('air').textContent=j.outputsLive?'ON AIR':'PREVIEW';$('air').classList.toggle('on',j.outputsLive);
      $('blk').classList.toggle('on',j.blackout);$('clr').classList.toggle('on',j.cleared);
      $('clr').textContent=j.cleared?'Show text':'Clear';
      $('what').textContent=(j.blackout?'BLANK · ':'')+(j.cleared?'CLEARED · ':'')+(j.live||'Nothing on screen');
      if(j.screenKey!=was.screenKey){$('prog').src=img('program',j.screenKey);if($('prog2'))$('prog2').src=$('prog').src}
      if($('what2'))$('what2').textContent='On screen · '+$('what').textContent;
      if(tab=='bible'){
        if(j.browse!=was.browse||j.translation!=was.translation)await loadChapter();
        else if(j.previewKey!=was.previewKey||j.selected!=was.selected)drawBible();
      }else if(j.livePlanItem!=was.livePlanItem||j.liveSlide!=was.liveSlide)draw();
    }
    async function library(){try{L=await api('/api/library')}catch(e){}}
    async function loadChapter(){try{C=await api('/api/chapter')}catch(e){};drawBible()}

    function go(t){tab=t;document.body.classList.toggle('bible',t=='bible');openID=null;openSlides=null;filter='';try{localStorage.setItem('tab',t)}catch(e){}
      document.querySelectorAll('nav button').forEach(b=>b.classList.toggle('on',b.dataset.t==t));
      $('view').replaceChildren();library().then(()=>t=='bible'?loadChapter():draw());window.scrollTo(0,0)}

    function draw(){
      if(tab=='bible')return drawBible();
      const v=$('view');
      if(tab!='service'&&!openID&&$('search')){drawList($('items'),tab=='songs'?L.songs:L.decks);return}   // keep the search box focused
      v.replaceChildren();if(!L){v.append(el('div','empty','Loading…'));return}
      if(tab=='service'){
        v.append(el('h3',null,(L.planName?L.planName+' · ':'')+L.planDate));
        if(!L.plan.length){v.append(el('div','empty','No items in this service yet.'));return}
        const list=el('div','list');
        L.plan.forEach(it=>{
          if(it.kind=='section'){const d=el('div','sec',it.title);d.onclick=()=>act('plan',it.id);list.append(d);return}
          const d=el('div');if(it.id==S.livePlanItem)d.classList.add('live');
          d.append(el('span','n',{song:'♪',deck:'▤',scripture:'✝',sermon:'✎',countdown:'⏱',media:'▣'}[it.kind]||'•'),el('span',null,it.title));
          d.onclick=()=>act('plan',it.id);list.append(d)});
        v.append(list);return
      }
      if(openID)return drawSlides(v);
      const items=tab=='songs'?L.songs:L.decks;
      const q=el('input');q.id='search';q.type='search';q.placeholder=tab=='songs'?'Search songs':'Search slides';q.value=filter;
      const list=el('div','list');list.id='items';
      q.oninput=()=>{filter=q.value;drawList(list,items)};v.append(q,list);drawList(list,items);
    }
    function drawList(list,items){
      list.replaceChildren();const f=filter.toLowerCase();
      const shown=items.filter(x=>x.title.toLowerCase().includes(f));
      if(!shown.length)list.append(el('div','empty','Nothing here.'));
      shown.forEach(x=>{const d=el('div');d.append(el('span',null,x.title));
        if(x.author)d.append(el('small',null,x.author));if(x.count!=null)d.append(el('small',null,x.count+' slides'));
        d.onclick=async()=>{openID=x.id;try{openSlides=await api('/api/slides?id='+encodeURIComponent(x.id))}catch(e){};draw();window.scrollTo(0,0)};list.append(d)})
    }
    function drawSlides(v){
      const b=el('button','back','‹ '+(tab=='songs'?'Songs':'Slides'));b.onclick=()=>{openID=null;$('view').replaceChildren();draw()};v.append(b);
      if(!openSlides){v.append(el('div','empty','Not found.'));return}
      v.append(el('h3',null,openSlides.title+' · tap a slide to show it'));
      const list=el('div','list');let last='';
      openSlides.slides.forEach(s=>{
        if(s.section&&s.section!=last){list.append(el('div','sec',s.section));last=s.section}
        const d=el('div');if(S.liveSlide!=null&&s.text==S.liveSlide)d.classList.add('live');
        d.append(el('span','n',String(s.i+1)),el('span','slide',s.text||' '));
        d.onclick=()=>act('slide',openID+':'+s.i);list.append(d)});
      v.append(list)
    }
    function drawBible(){
      const v=$('view');
      if(!$('ref')){
        v.replaceChildren();
        const row=el('div','row');const q=el('input');q.id='ref';q.placeholder='Type a reference: john 3 16';
        q.autocomplete='off';q.autocapitalize='off';q.setAttribute('autocorrect','off');q.enterKeyHint='go';
        q.oninput=()=>{clearTimeout(typing);typing=setTimeout(()=>q.value.trim()&&act('browse',q.value),300)};
        q.onkeydown=async e=>{if(e.key=='Enter'){e.preventDefault();clearTimeout(typing);if(await act('browse',q.value))await act('showselected');q.blur()}};
        const tr=el('select');tr.id='tr';tr.onchange=()=>act('translation',tr.value);
        row.append(q,tr);
        const ch=el('div','chap');const p=el('button',null,'◀');p.onclick=()=>act('chapter',-1);
        const n=el('button',null,'▶');n.onclick=()=>act('chapter',1);const lab=el('b');lab.id='chl';ch.append(p,lab,n);
        const pair=el('div','pair');
        const a=el('div'),as=el('div','screen'),ai=el('img');ai.id='prog2';ai.alt='What the screen shows';ai.src=$('prog').src;as.append(ai);
        const at=el('div','cap','On screen · '+$('what').textContent);at.id='what2';a.append(as,at);
        const b=el('div'),bs=el('div','screen'),pi=el('img');pi.id='pv';pi.alt='The picked verse';bs.append(pi);
        const ps=el('div','cap');ps.id='pvl';b.append(bs,ps);pair.append(a,b);
        const list=el('div','list');list.id='verses';
        const show=el('button','go','Show');show.id='show';show.onclick=()=>act('showselected');
        v.append(row,ch,pair,list,show);
      }
      const tr=$('tr');if(L&&tr.options.length!=L.translations.length)tr.replaceChildren(...L.translations.map(t=>el('option',null,t)));
      if(S.translation&&document.activeElement!=tr)tr.value=S.translation;
      if(!C)return;
      $('chl').textContent=C.label;$('pvl').textContent=S.selected?'Selected · '+S.selected:'Tap a verse to select it';
      if(S.previewKey&&$('pv').dataset.k!=S.previewKey){$('pv').dataset.k=S.previewKey;$('pv').src=img('preview',S.previewKey)}
      $('show').textContent=S.selected?'Show '+S.selected:'Show';
      const list=$('verses');list.replaceChildren();
      const sel=(S.selected||'').split(':')[1];const r=sel?sel.split('-').map(Number):[0];const a=r[0],b=r[1]||a;
      C.verses.forEach(x=>{const d=el('div');if(x.n>=a&&x.n<=b&&S.browse==C.label)d.classList.add('sel');
        if(S.live&&S.live==C.label+':'+x.n)d.classList.add('live');
        d.append(el('span','n',String(x.n)),el('span',null,x.text));
        d.onclick=()=>d.classList.contains('sel')?act('showselected'):act('select',x.n);list.append(d)});
    }
    status().then(()=>go(tab));setInterval(status,1200);setInterval(library,15000);
    </script></body></html>
    """#
}
