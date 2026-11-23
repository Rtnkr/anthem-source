import AppKit
import SwiftUI

// MARK: - What the phone remote reads

extension AppState {
    func remoteData(_ path: String, _ query: [String: String]) -> [String: Any]? {
        let look = PhoneRemote.look(outputTheme("main"))
        switch path {
        case "/api/library":
            let key = ServicePlan.key(planDate)
            return ["planDate": planDate.formatted(date: .complete, time: .omitted), "planName": library.planNames[key] ?? "",
                    "plan": plan.map { item -> [String: Any] in
                        let first = remoteThumbContent(item)
                        return ["id": item.id.uuidString, "kind": item.kind.rawValue, "title": item.label ?? item.title, "ref": item.refID?.uuidString ?? "",
                                "count": slides(for: item)?.count ?? 0, "v": first.map { PhoneRemote.version($0, look) } ?? ""]
                    },
                    "songs": library.songs.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                        .map { ["id": $0.id.uuidString, "title": $0.title, "author": $0.author] },
                    "decks": library.decks.map { d -> [String: Any] in
                        ["id": d.id.uuidString, "title": d.title, "count": d.slides.count,
                         "v": d.slides.first.map { PhoneRemote.version(.slide($0), look) } ?? ""]
                    },
                    "translations": translations.map(\.id), "translation": selectedID]
        case "/api/slides":
            let id = query["id"] ?? ""
            let found: (String, [Slide])? = library.songs.first { $0.id.uuidString == id }.map { ($0.title, $0.slides) }
                ?? library.decks.first { $0.id.uuidString == id }.map { ($0.title, $0.slides) }
            guard let (title, slides) = found else { return nil }
            return ["title": title, "slides": slides.enumerated().map { i, s in
                ["i": i, "section": s.section ?? "", "text": s.body, "label": s.body.isEmpty ? s.title : s.body,
                 "v": PhoneRemote.version(.slide(s), look)]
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

    /// What a service item's thumbnail shows: its first slide, or its passage.
    func remoteThumbContent(_ item: ServiceItem) -> LiveContent? {
        if item.kind == .scripture, let v = item.verses { return .verse(v) }
        return slides(for: item)?.first.map { .slide($0) }
    }

    func remotePicture(_ path: String, _ q: [String: String]) -> Data? {
        if path == "/api/thumb.jpg" {
            let content: LiveContent?
            if let id = q["item"] {
                content = plan.first { $0.id.uuidString == id }.flatMap(remoteThumbContent)
            } else {
                let id = q["id"] ?? "", i = Int(q["i"] ?? "") ?? 0
                let slides = library.songs.first { $0.id.uuidString == id }?.slides ?? library.decks.first { $0.id.uuidString == id }?.slides ?? []
                content = slides.indices.contains(i) ? .slide(slides[i]) : nil
            }
            guard let content else { return nil }
            return render(content, scale: 0.2, alert: nil, blackout: false)
        }
        let program = q["which"] != "preview"
        return render(program ? displayed : preview.map { .verse($0) }, scale: 0.5,
                      alert: program ? alert(for: "main") : nil, blackout: program && blackout)
    }

    /// The main output's look, drawn as a JPEG. Video and see-through backgrounds show as black: a still can't hold them.
    private func render(_ content: LiveContent?, scale: CGFloat, alert: String?, blackout: Bool) -> Data? {
        let theme = PhoneRemote.look(outputTheme("main"))
        let sig = "\(scale)|\(PhoneRemote.signature(content))|\(theme)|\(blackout)|\(selectedID)|\(alert ?? "")"
        if let d = PhoneRemote.cache[sig] { return d }
        let r = ImageRenderer(content: OutputCanvas(content: content, translation: outputTranslation("main"), theme: theme,
                                                    animated: false, alert: alert, blackout: blackout))
        r.scale = scale
        guard let cg = r.cgImage, let jpg = NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.75])
        else { return nil }
        if PhoneRemote.cache.count > 400 { PhoneRemote.cache.removeAll() }
        PhoneRemote.cache[sig] = jpg
        return jpg
    }
}

// MARK: - The phone page

enum PhoneRemote {
    @MainActor static var cache: [String: Data] = [:]

    static func look(_ t: Theme) -> Theme {
        var t = t
        if t.background == .video || t.background == .transparent { t.background = .solid; t.color1 = .black }
        return t
    }
    /// Slides are rebuilt with new ids each time, so a thumbnail is named by what it shows, not by id.
    static func signature(_ c: LiveContent?) -> String {
        switch c {
        case .verse(let r)?: return "v|\(r.label)"
        case .slide(let s)?: return "s|\(s.kind)|\(s.title)|\(s.body)|\(s.media ?? "")|\(s.until?.timeIntervalSince1970 ?? 0)"
        case nil: return "none"
        }
    }
    /// Goes in the thumbnail's address so the phone can cache it until the slide or the theme changes.
    static func version(_ c: LiveContent, _ theme: Theme) -> String { String(UInt(bitPattern: "\(signature(c))|\(theme)".hashValue), radix: 36) }

    /// Open http://<this Mac>.local:8080/?key=… on a phone on the same Wi-Fi. Text from the library goes in with
    /// textContent only, never as HTML. Phones get one column; tablets and laptops get the screen on the left.
    static let page = #"""
    <!doctype html><html lang="en"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
    <meta name="mobile-web-app-capable" content="yes"><meta name="apple-mobile-web-app-capable" content="yes"><meta name="theme-color" content="#0e0e10">
    <title>Anthem Remote</title><style>
    :root{--bg:#0e0e10;--card:#1b1b1f;--card2:#232329;--line:#2a2a30;--text:#f2f2f5;--dim:#8d8d96;--accent:#3d7bfd;--red:#e5484d;--sel:#1f3a7a}
    *{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
    body{margin:0;background:var(--bg);color:var(--text);font:16px -apple-system,system-ui,sans-serif;padding-bottom:calc(64px + env(safe-area-inset-bottom))}
    header{position:sticky;top:0;z-index:5;background:var(--bg);padding:10px 14px 8px;padding-top:calc(10px + env(safe-area-inset-top))}
    .top{display:flex;align-items:center;gap:10px;margin-bottom:8px}
    .top b{font-size:17px}
    .top .cap{flex:1;margin:0}
    .pill{font:700 12px -apple-system,system-ui;padding:7px 12px;border-radius:99px;background:var(--card);color:var(--dim);border:0;flex:none}
    .pill.on{background:var(--red);color:#fff}
    .screen{position:relative;aspect-ratio:16/9;border-radius:10px;overflow:hidden;background:#000;border:1px solid var(--line)}
    .screen img{width:100%;height:100%;display:block;object-fit:contain}
    header .screen{max-height:28vh;margin:0 auto}
    .cap{font-size:12px;color:var(--dim);margin-top:5px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
    .bar{display:grid;grid-template-columns:1fr 1.2fr 1.2fr 1fr;gap:8px;margin-top:8px}
    button{font:600 15px -apple-system,system-ui;border:0;border-radius:10px;padding:12px 6px;background:var(--card);color:var(--text);cursor:pointer}
    button:active{opacity:.55} button.warn.on{background:#fff;color:#000}
    main{padding:6px 14px 14px}
    input,select{font:16px -apple-system,system-ui;padding:11px 12px;border-radius:10px;border:1px solid var(--line);background:var(--card);color:var(--text);width:100%}
    .row{display:flex;gap:8px;align-items:center;margin:8px 0}
    .row select{width:auto;flex:none}
    h3{font-size:12px;letter-spacing:.06em;text-transform:uppercase;color:var(--dim);margin:16px 2px 6px}
    .list>div{padding:13px 12px;border-radius:10px;background:var(--card);margin-bottom:6px;display:flex;gap:10px;align-items:baseline;cursor:pointer}
    .list>div:active{opacity:.6} .list small{color:var(--dim);font-size:13px;margin-left:auto;text-align:right}
    .live{outline:3px solid var(--red);outline-offset:-1px} .list>div.sel{background:var(--sel)}
    .list .n{color:var(--dim);font-size:13px;min-width:22px;text-align:right;flex:none}
    .sec{font-size:12px;letter-spacing:.06em;text-transform:uppercase;color:var(--dim);margin:14px 2px 6px}
    .slide{white-space:pre-line;line-height:1.35}
    /* Service: sections are bands, items have a picture */
    .band{display:flex;align-items:center;justify-content:space-between;background:var(--card2);margin:14px -14px 6px;padding:9px 14px;font:700 13px -apple-system,system-ui;letter-spacing:.07em;text-transform:uppercase}
    .band button{font-size:12px;padding:6px 10px;background:var(--card);letter-spacing:0;text-transform:none}
    .item{display:flex;align-items:center;gap:12px;padding:6px;border-radius:10px;margin-bottom:4px;cursor:pointer}
    .item:active{background:var(--card)}
    .thumb{width:104px;aspect-ratio:16/9;border-radius:6px;background:#000;object-fit:cover;flex:none;border:1px solid var(--line)}
    .noth{width:104px;aspect-ratio:16/9;border-radius:6px;background:var(--card);flex:none;display:flex;align-items:center;justify-content:center;color:var(--dim);font-size:20px}
    .item .t{flex:1;min-width:0}.item .t div{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}.item small{color:var(--dim);font-size:13px}
    /* Slides as pictures */
    .grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:10px}
    .grid .sec{grid-column:1/-1;margin:8px 2px 0}
    .cell{cursor:pointer;border-radius:8px;padding:3px}
    .cell img{width:100%;aspect-ratio:16/9;display:block;border-radius:6px;background:#000}
    .cell .cap{text-align:center}
    .cell.live{outline:3px solid var(--red);outline-offset:0}
    .seg{display:inline-flex;background:var(--card);border-radius:9px;padding:3px}
    .seg button{padding:6px 12px;font-size:13px;background:none;color:var(--dim)} .seg button.on{background:var(--card2);color:var(--text)}
    .head{display:flex;align-items:center;justify-content:space-between;gap:8px;margin:4px 0 8px}
    .head h3{margin:0}
    .chap{display:flex;align-items:center;gap:8px;margin:8px 0}.chap b{flex:1;text-align:center}.chap button{width:56px}
    .go{position:sticky;bottom:calc(72px + env(safe-area-inset-bottom));margin-top:10px;width:100%;padding:15px;background:var(--accent);font-size:17px;box-shadow:0 6px 20px rgba(0,0,0,.5)}
    .pair{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin:8px 0}
    body.bible header .screen,body.bible header #what{display:none}
    nav{position:fixed;left:0;right:0;bottom:0;display:grid;grid-template-columns:repeat(4,1fr);background:#141417;border-top:1px solid var(--line);padding-bottom:env(safe-area-inset-bottom);z-index:6}
    nav button{background:none;border-radius:0;padding:15px 0 13px;color:var(--dim);font-size:14px}
    nav button.on{color:var(--accent)}
    #toast{position:fixed;left:50%;transform:translateX(-50%);bottom:calc(84px + env(safe-area-inset-bottom));background:#333;padding:10px 14px;border-radius:10px;font-size:14px;display:none;z-index:9;max-width:90%}
    .empty{color:var(--dim);padding:20px 4px;text-align:center}
    .back{background:none;color:var(--accent);padding:8px 0;font-size:16px}
    /* Tablets and laptops: the screen and controls stay on the left, the lists scroll on the right. */
    @media (min-width:860px){
      body{display:grid;grid-template-columns:minmax(340px,480px) minmax(380px,640px);grid-template-rows:auto 1fr;justify-content:center;column-gap:28px;padding-bottom:0}
      header{grid-column:1;grid-row:1/3;height:100vh;padding-top:20px}
      header .screen{max-height:none}
      nav{position:sticky;top:0;grid-column:2;grid-row:1;border:0;border-bottom:1px solid var(--line);background:var(--bg);padding:0}
      main{grid-column:2;grid-row:2;padding:6px 0 30px}
      .band{margin:14px 0 6px;border-radius:8px}
      body.bible header .screen,body.bible header #what{display:block}
      .pair{grid-template-columns:1fr}.pair>div:first-child{display:none}.pair .screen{max-width:340px}
      .go{bottom:14px}
      #toast{bottom:24px}
    }
    </style></head><body>
    <header>
      <div class="top"><b>Anthem</b><div class="cap" id="state"></div><button class="pill" id="air" onclick="act('live')">PREVIEW</button></div>
      <div class="screen"><img id="prog" alt="What the screen shows"></div><div class="cap" id="what">Connecting…</div>
      <div class="bar">
        <button onclick="act('prev')" aria-label="Previous">◀</button>
        <button id="clr" class="warn" onclick="act('toggleclear')">Clear</button>
        <button id="blk" class="warn" onclick="act('black')">Blank</button>
        <button onclick="act('next')" aria-label="Next">▶</button>
      </div>
    </header>
    <nav>
      <button data-t="service" onclick="go('service')">Service</button>
      <button data-t="bible" onclick="go('bible')">Bible</button>
      <button data-t="songs" onclick="go('songs')">Songs</button>
      <button data-t="slides" onclick="go('slides')">Slides</button>
    </nav>
    <main id="view"></main>
    <div id="toast"></div>
    <script>
    window.onerror=(m)=>toast('Remote page error: '+m);window.onunhandledrejection=e=>toast('Remote page error: '+e.reason);
    const K=new URLSearchParams(location.search).get('key')||'';
    const H={'Content-Type':'application/json','X-Anthem-Key':K};
    let S={},L=null,C=null,tab='service',open=null,filter='',typing=null,mode='pictures';
    try{tab=location.hash.slice(1)||localStorage.getItem('tab')||'service';mode=localStorage.getItem('mode')||'pictures'}catch(e){}
    const $=id=>document.getElementById(id);
    function el(tag,cls,text){const e=document.createElement(tag);if(cls)e.className=cls;if(text!=null)e.textContent=text;return e}
    function toast(t){const e=$('toast');e.textContent=t;e.style.display='block';clearTimeout(e.t);e.t=setTimeout(()=>e.style.display='none',2500)}
    async function api(p){const r=await fetch(p,{headers:H});if(r.status==401)throw 'key';return r.json()}
    async function act(a,v){
      try{const r=await fetch('/api/control',{method:'POST',headers:H,body:JSON.stringify(v==null?{action:a}:{action:a,value:String(v)})});
        const j=await r.json();if(!j.ok)toast(j.error);await status();return j.ok}catch(e){toast('No connection to Anthem');return false}
    }
    function img(which,key){return '/api/screen.jpg?which='+which+'&key='+encodeURIComponent(K)+'&k='+encodeURIComponent(key)}
    function thumb(q,v){const i=el('img','thumb');i.loading='lazy';i.alt='';i.src='/api/thumb.jpg?key='+encodeURIComponent(K)+'&'+q+'&v='+encodeURIComponent(v||Date.now());return i}

    async function status(){
      let j;try{j=await api('/api/status')}catch(e){$('what').textContent=e=='key'?'Open this page from the link in Anthem Settings':'No connection';return}
      const was=S;S=j;
      $('air').textContent=j.outputsLive?'ON AIR':'PREVIEW';$('air').classList.toggle('on',j.outputsLive);
      $('blk').classList.toggle('on',j.blackout);$('clr').classList.toggle('on',j.cleared);
      $('clr').textContent=j.cleared?'Show text':'Clear';
      $('what').textContent=(j.blackout?'BLANK · ':'')+(j.cleared?'CLEARED · ':'')+(j.live||'Nothing on screen');
      $('state').textContent=j.translation;
      if(j.screenKey!=was.screenKey){$('prog').src=img('program',j.screenKey);if($('prog2'))$('prog2').src=$('prog').src}
      if($('what2'))$('what2').textContent='On screen · '+$('what').textContent;
      if(tab=='bible'){
        if(j.browse!=was.browse||j.translation!=was.translation)await loadChapter();
        else if(j.previewKey!=was.previewKey||j.selected!=was.selected)drawBible();
      }
      mark();
    }
    // Only the red "on screen" outline moves; lists aren't rebuilt (their pictures stay put).
    function mark(){
      document.querySelectorAll('[data-item]').forEach(e=>e.classList.toggle('live',e.dataset.item==S.livePlanItem));
      // Same words can repeat in a song (a chorus): the slide's place decides which one is on screen.
      document.querySelectorAll('[data-text]').forEach(e=>e.classList.toggle('live',S.liveSlide!=null&&e.dataset.text==S.liveSlide&&e.dataset.i==String(S.liveIndex)));
    }
    async function library(){try{L=await api('/api/library')}catch(e){}}
    async function loadChapter(){try{C=await api('/api/chapter')}catch(e){};drawBible()}

    function go(t){tab=t;open=null;filter='';try{localStorage.setItem('tab',t)}catch(e){}
      document.body.classList.toggle('bible',t=='bible');
      document.querySelectorAll('nav button').forEach(b=>b.classList.toggle('on',b.dataset.t==t));
      $('view').replaceChildren();library().then(()=>t=='bible'?loadChapter():draw());window.scrollTo(0,0)}

    async function openSlides(id,title,item){
      open={id,title,item,from:tab,data:null};draw();
      try{open.data=await api('/api/slides?id='+encodeURIComponent(id))}catch(e){};draw();window.scrollTo(0,0)
    }

    function draw(){
      if(tab=='bible')return drawBible();
      const v=$('view');
      if(open)return drawSlides(v);
      if(tab!='service'&&$('search')){drawList($('items'),tab=='songs'?L.songs:L.decks);return}   // keep the search box focused
      v.replaceChildren();if(!L){v.append(el('div','empty','Loading…'));return}
      if(tab=='service')return drawService(v);
      const items=tab=='songs'?L.songs:L.decks;
      const q=el('input');q.id='search';q.type='search';q.placeholder=tab=='songs'?'Search songs':'Search slides';q.value=filter;
      const list=el('div',tab=='songs'?'list':'');list.id='items';list.style.marginTop='8px';
      q.oninput=()=>{filter=q.value;drawList(list,items)};v.append(q,list);drawList(list,items);
    }
    function drawService(v){
      v.append(el('h3',null,(L.planName?L.planName+' · ':'')+L.planDate));
      if(!L.plan.length){v.append(el('div','empty','No items in this service.'));return}
      const icon={song:'♪',deck:'▤',scripture:'✝',sermon:'✎',countdown:'⏱',media:'▣',timerStart:'⏲',timerStop:'⏹'};
      const kind={song:'Song',deck:'Slides',scripture:'Scripture',sermon:'Sermon',countdown:'Countdown',media:'Picture or video',timerStart:'Start timer',timerStop:'Stop timer'};
      L.plan.forEach((it,n)=>{
        if(it.kind=='section'){const b=el('div','band');b.append(el('span',null,it.title));
          const next=L.plan[n+1];   // an empty section has nothing to start
          if(next&&next.kind!='section'){const s=el('button',null,'Start');s.onclick=()=>act('plan',it.id);b.append(s)}
          v.append(b);return}
        const d=el('div','item');d.dataset.item=it.id;
        d.append(it.v?thumb('item='+it.id,it.v):el('div','noth',icon[it.kind]||'•'));
        const t=el('div','t');t.append(el('div',null,it.title),el('small',null,kind[it.kind]+(it.count>1?' · '+it.count+' slides':'')));d.append(t);
        // A song or deck opens so you can pick the slide; anything else goes straight up.
        d.onclick=()=>(it.kind=='song'||it.kind=='deck')&&it.ref?openSlides(it.ref,it.title,it.id):act('plan',it.id);
        v.append(d)});
      mark();
    }
    function drawList(list,items){
      list.replaceChildren();const f=filter.toLowerCase();
      const shown=items.filter(x=>x.title.toLowerCase().includes(f));
      if(!shown.length)list.append(el('div','empty','Nothing here.'));
      shown.forEach(x=>{
        let d;
        if(tab=='slides'){d=el('div','item');d.append(x.v?thumb('id='+x.id+'&i=0',x.v):el('div','noth','▤'));
          const t=el('div','t');t.append(el('div',null,x.title),el('small',null,x.count+' slides'));d.append(t)}
        else{d=el('div');d.append(el('span',null,x.title));if(x.author)d.append(el('small',null,x.author))}
        d.onclick=()=>openSlides(x.id,x.title,null);list.append(d)})
    }
    function drawSlides(v){
      v.replaceChildren();
      const b=el('button','back','‹ '+{service:'Service',songs:'Songs',slides:'Slides'}[open.from]);b.onclick=()=>{open=null;$('view').replaceChildren();draw()};
      const seg=el('div','seg');['pictures','words'].forEach(m=>{const x=el('button',mode==m?'on':'',m=='pictures'?'Pictures':'Words');
        x.onclick=()=>{mode=m;try{localStorage.setItem('mode',m)}catch(e){};drawSlides(v)};seg.append(x)});
      const head=el('div','head');head.append(b,seg);v.append(head);
      v.append(el('h3',null,open.title+' · tap a slide to show it'));
      if(!open.data){v.append(el('div','empty','Loading…'));return}
      const box=el('div',mode=='pictures'?'grid':'list');let last='';
      const send=i=>act('slide',open.id+':'+i+(open.item?':'+open.item:''));
      open.data.slides.forEach(s=>{
        if(s.section&&s.section!=last){box.append(el('div','sec',s.section));last=s.section}
        let d;
        if(mode=='pictures'){d=el('div','cell');const i=thumb('id='+open.id+'&i='+s.i,s.v);i.className='';d.append(i,el('div','cap',(s.i+1)+'  '+(s.label.split('\n')[0]||'')))}
        else{d=el('div');d.append(el('span','n',String(s.i+1)),el('span','slide',s.label||' '))}
        d.dataset.text=s.text;d.dataset.i=s.i;d.onclick=()=>send(s.i);box.append(d)});
      v.append(box);mark();
    }
    function drawBible(){
      const v=$('view');
      if(!$('ref')){
        v.replaceChildren();
        const row=el('div','row');const q=el('input');q.id='ref';q.placeholder='John 3:16';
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
    // On a laptop: arrows (and a presentation clicker's Page Up/Down) step back and forth, like the app; never while typing.
    document.addEventListener('keydown',e=>{
      const typing=/^(INPUT|SELECT|TEXTAREA)$/.test(document.activeElement.tagName);
      if(e.key=='Escape'&&typing){document.activeElement.blur();return}
      if(typing||e.metaKey||e.ctrlKey||e.altKey||e.repeat)return;
      if(['ArrowRight','ArrowDown','PageDown'].includes(e.key)){e.preventDefault();act('next')}
      else if(['ArrowLeft','ArrowUp','PageUp'].includes(e.key)){e.preventDefault();act('prev')}
      else if(e.key=='Enter'&&tab=='bible'&&S.selected){e.preventDefault();act('showselected')}
    });
    status().then(()=>go(tab));setInterval(status,1200);setInterval(library,15000);
    </script></body></html>
    """#
}
