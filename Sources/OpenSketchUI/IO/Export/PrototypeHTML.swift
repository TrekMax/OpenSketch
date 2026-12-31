import Foundation

extension M3PackageExporter {
    /// Only a UUID and a Base64 payload are interpolated. User text is read
    /// from JSON and assigned via textContent or an attribute.
    static func prototypeHTML(payload: String, startPageID: UUID) -> Data {
        Data("""
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>OpenSketch Preview</title>
        <style>
        body{margin:0;background:#eee;font:14px system-ui}
        nav{position:sticky;top:0;background:white;padding:8px;z-index:1}
        main{overflow:auto;height:calc(100vh - 48px)}
        #stage{position:relative;max-width:100%;margin:auto;overflow:hidden;background:white}
        svg{display:block;width:100%;height:auto}
        [role=link]{cursor:pointer}
        .panel{position:absolute;inset:0}
        .panel>svg{position:absolute}
        .dimmed{background:rgba(0,0,0,.32)}
        [inert],[inert] *{pointer-events:none!important}
        @keyframes fade{from{opacity:0}}
        @keyframes fromLeft{from{transform:translateX(-100%)}}
        @keyframes fromRight{from{transform:translateX(100%)}}
        @keyframes fromTop{from{transform:translateY(-100%)}}
        @keyframes fromBottom{from{transform:translateY(100%)}}
        @media(prefers-reduced-motion:reduce){svg{animation:none!important}}
        </style></head>
        <body><nav><button id="back" aria-label="Back">←</button> <select id="pages" aria-label="Page"></select></nav>
        <main id="preview"><div id="stage"><div id="base"></div></div></main>
        <script>
        const decode=s=>new TextDecoder().decode(Uint8Array.from(atob(s),c=>c.charCodeAt(0)));
        const pages=JSON.parse(decode('\(payload)')), select=document.getElementById('pages'), view=document.getElementById('preview');
        const stage=document.getElementById('stage'), base=document.getElementById('base'), history=[];
        let current=null, panel=null;
        for(const p of pages){const o=document.createElement('option');o.value=p.id;o.textContent=p.name;select.append(o)}
        function closePanel(restoreFocus=true){
          if(!panel)return false;
          const old=panel;
          panel=null;
          old.layer.remove();
          base.inert=false;
          if(restoreFocus&&old.trigger==='tap')old.source.focus({preventScroll:true});
          return true;
        }
        function back(){
          if(closePanel())return;
          const prior=history.pop();
          if(prior)show(prior.id,prior.frame,null,false);
        }
        function screen(id,frame,asPanel){
          const p=pages.find(item=>item.id===id);
          if(!p)return null;
          const xml=new DOMParser().parseFromString(decode(p.svg),'image/svg+xml');
          const svg=document.importNode(xml.documentElement,true);
          if(frame){
            const bounds=p.frames[frame], target=svg.querySelector('[data-node-id="'+frame+'"]');
            if(!bounds||!target)return null;
            svg.setAttribute('viewBox',bounds.join(' '));
            svg.setAttribute('width',bounds[2]);
            svg.setAttribute('height',bounds[3]);
            for(const item of svg.querySelectorAll('[data-node-id]')){
              if(!item.contains(target)&&!target.contains(item))item.setAttribute('display','none');
            }
          }
          if(asPanel){
            // Two frames from the same page share paint, mask and clip IDs.
            for(const el of svg.querySelectorAll('[id]'))el.id='panel-'+el.id;
            for(const el of svg.querySelectorAll('*'))for(const attr of el.attributes){
              if(attr.value.includes('url(#')&&!attr.name.startsWith('data-'))attr.value=attr.value.replaceAll('url(#','url(#panel-');
            }
          }
          // Decorative siblings painted above a hotspot must not intercept it.
          // SVG descendants inherit this, except our explicit transparent hits.
          for(const group of svg.querySelectorAll('[data-node-id]'))group.setAttribute('pointer-events','none');
          for(const link of p.links){
            const node=svg.querySelector('[data-node-id="'+link.node+'"]');
            if(!node||node.closest('[display="none"]'))continue;
            const hit=document.createElementNS('http://www.w3.org/2000/svg','rect');
            hit.setAttribute('width',link.width);
            hit.setAttribute('height',link.height);
            hit.setAttribute('fill','transparent');
            hit.setAttribute('pointer-events','all');
            node.prepend(hit);
            node.setAttribute('role','link');
            node.setAttribute('tabindex','0');
            node.setAttribute('aria-label',link.back?'Back':pages.find(item=>item.id===link.target)?.name||'Page');
            const trigger=link.overlay?.trigger||'tap';
            const go=(e,keyboard=false)=>{
              e.stopPropagation();
              if(link.back)back();
              else if(link.overlay)openPanel(link,node,keyboard?'tap':trigger);
              else show(link.target,link.frame,link);
            };
            node.addEventListener('click',e=>{if(trigger==='tap')go(e);else e.stopPropagation()});
            node.addEventListener('keydown',e=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();go(e,true)}});
            if(trigger==='hover'){
              node.addEventListener('pointerenter',e=>{if(e.pointerType!=='touch')go(e)});
              node.addEventListener('pointerleave',()=>{if(panel?.source===node&&panel.trigger==='hover')closePanel()});
            }
            if(trigger==='press')node.addEventListener('pointerdown',e=>{if(e.button===0)go(e)});
          }
          return svg;
        }
        function animate(svg,link){
          if(link&&link.transition!=='instant')svg.style.animation=link.transition+' '+link.duration+'ms ease-out';
        }
        function show(id,frame=null,link=null,remember=true){
          const svg=screen(id,frame,false);
          if(!svg)return;
          closePanel(false);
          if(current&&remember&&(current.id!==id||current.frame!==frame))history.push(current);
          current={id,frame};
          select.value=id;
          stage.style.width=svg.viewBox.baseVal.width+'px';
          base.replaceChildren(svg);
          animate(svg,link);
          view.scrollTop=0;
          view.scrollLeft=0;
        }
        function openPanel(link,source,trigger){
          if(panel&&trigger!=='tap')return;
          const svg=screen(link.target,link.frame,true);
          if(!svg||!link.frame)return;
          const b=base.firstElementChild.viewBox.baseVal, o=svg.viewBox.baseVal, options=link.overlay;
          const scale=Math.min(1,b.width/o.width,b.height/o.height);
          const w=100*o.width*scale/b.width,h=100*o.height*scale/b.height;
          svg.style.width=w+'%';
          svg.style.left=(100-w)*(options.anchor%3)/2+'%';
          svg.style.top=(100-h)*Math.floor(options.anchor/3)/2+'%';
          const layer=document.createElement('div');
          layer.className=options.dimmed?'panel dimmed':'panel';
          const opener=panel?.source||source;
          closePanel(false);
          panel={layer,source:opener,trigger,closeOutside:options.closeOutside};
          if(trigger==='tap'){
            layer.setAttribute('role','dialog');
            layer.setAttribute('aria-label',source.getAttribute('aria-label'));
            layer.tabIndex=-1;
            base.inert=true;
          }else layer.inert=true;
          layer.append(svg);
          stage.append(layer);
          animate(svg,link);
          if(trigger==='tap')layer.focus({preventScroll:true});
        }
        view.addEventListener('click',e=>{
          if(panel?.trigger==='tap'&&panel.closeOutside&&!panel.layer.firstElementChild.contains(e.target))closePanel();
        });
        const release=()=>{if(panel?.trigger==='press')closePanel()};
        window.addEventListener('pointerup',release);
        window.addEventListener('pointercancel',release);
        window.addEventListener('blur',()=>{if(panel?.trigger!=='tap')closePanel()});
        window.addEventListener('keydown',e=>{if(e.key==='Escape'&&closePanel())e.preventDefault()});
        select.onchange=()=>show(select.value);
        document.getElementById('back').onclick=back;
        const first=pages.find(item=>item.id==='\(startPageID.uuidString)');
        if(first)show(first.id,first.frames[first.start]?first.start:null,null,false);
        </script></body></html>
        """.utf8)
    }
}
