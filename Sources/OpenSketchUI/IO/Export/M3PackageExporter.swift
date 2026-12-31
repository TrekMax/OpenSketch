import AppKit
import OpenSketchCore

@MainActor enum M3PackageExporter {
    static func html(page: DesignPage, bounds: CGRect) throws -> Data {
        try html(document: DesignDocument(pages: [page]), startPageID: page.id, bounds: [page.id: bounds])
    }

    static func html(document: DesignDocument, startPageID: UUID, bounds: [UUID: CGRect] = [:]) throws -> Data {
        struct Link: Encodable {
            let node: String, target: String, transition: String
            let frame: String?
            let back: Bool
            let width: CGFloat, height: CGFloat
        }
        struct Page: Encodable {
            let id: String, name: String, svg: String
            let links: [Link]
            let frames: [String: [CGFloat]]
            let start: String?
        }
        let frameBoxes = document.pages.map { page in
            var boxes = [String: [CGFloat]]()
            for frame in PrototypeScene(page).frames {
                let rect = frame.rect
                boxes[frame.node.id.uuidString] = [rect.minX, rect.minY, rect.width, rect.height]
            }
            return boxes
        }
        let pages = try document.pages.enumerated().map { index, page in
            let svg = try SVGExporter.data(page: page, bounds: bounds[page.id] ?? CGRect(origin: .zero, size: page.size))
            let links = PrototypeScene(page).interactions.compactMap { layer -> Link? in
                let node = layer.node
                guard let link = node.prototypeLink else { return nil }
                if link.goesBack != true {
                    guard let i = document.pages.firstIndex(where: { $0.id == link.targetPageID }) else { return nil }
                    if let frame = link.targetFrameID, frameBoxes[i][frame.uuidString] == nil { return nil }
                }
                return Link(node: node.id.uuidString, target: link.targetPageID.uuidString,
                            transition: link.transition.rawValue, frame: link.targetFrameID?.uuidString,
                            back: link.goesBack == true, width: node.frame.width, height: node.frame.height)
            }
            return Page(id: page.id.uuidString, name: page.name, svg: svg.base64EncodedString(),
                        links: links, frames: frameBoxes[index], start: page.prototypeStartFrameID?.uuidString)
        }
        let payload = try JSONEncoder().encode(pages).base64EncodedString()
        return Data("""
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>OpenSketch Preview</title>
        <style>body{margin:0;background:#eee;font:14px system-ui}nav{position:sticky;top:0;background:white;padding:8px;z-index:1}main{overflow:auto;height:calc(100vh - 48px)}svg{display:block;max-width:100%;height:auto;margin:auto}.fade{animation:fade .2s}@keyframes fade{from{opacity:0}to{opacity:1}}[role=link]{cursor:pointer}</style></head>
        <body><nav><button id="back" aria-label="Back">←</button> <select id="pages" aria-label="Page"></select></nav><main id="preview"></main>
        <script>
        const decode=s=>new TextDecoder().decode(Uint8Array.from(atob(s),c=>c.charCodeAt(0)));
        const pages=JSON.parse(decode('\(payload)')), select=document.getElementById('pages'), view=document.getElementById('preview'), history=[];
        let current=null;
        for(const p of pages){const o=document.createElement('option');o.value=p.id;o.textContent=p.name;select.append(o)}
        function back(){
          const prior=history.pop();
          if(prior)show(prior.id,prior.frame,'instant',false);
        }
        function show(id,frame=null,transition='instant',remember=true){
          const p=pages.find(item=>item.id===id);
          if(!p)return;
          if(current&&remember)history.push(current);
          current={id,frame};
          select.value=id;
          const xml=new DOMParser().parseFromString(decode(p.svg),'image/svg+xml');
          const svg=document.importNode(xml.documentElement,true);
          const bounds=p.frames[frame];
          if(bounds){
            svg.setAttribute('viewBox',bounds.join(' '));
            svg.setAttribute('width',bounds[2]);
            svg.setAttribute('height',bounds[3]);
            const target=svg.querySelector('[data-node-id="'+frame+'"]');
            for(const item of svg.querySelectorAll('[data-node-id]')){
              if(target&&!item.contains(target)&&!target.contains(item))item.setAttribute('display','none');
            }
          }
          view.replaceChildren(svg);
          view.className=transition==='fade'?'fade':'';
          view.scrollTop=0;
          for(const link of p.links){
            const node=svg.querySelector('[data-node-id="'+link.node+'"]');
            if(!node)continue;
            const hit=document.createElementNS('http://www.w3.org/2000/svg','rect');
            hit.setAttribute('width',link.width);
            hit.setAttribute('height',link.height);
            hit.setAttribute('fill','transparent');
            hit.setAttribute('pointer-events','all');
            node.prepend(hit);
            node.setAttribute('role','link');
            node.setAttribute('tabindex','0');
            node.setAttribute('aria-label',link.back?'Back':pages.find(item=>item.id===link.target)?.name||'Page');
            const go=e=>{e.stopPropagation();if(link.back)back();else show(link.target,link.frame,link.transition)};
            node.addEventListener('click',go);
            node.addEventListener('keydown',e=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();go(e)}});
          }
        }
        select.onchange=()=>show(select.value);
        document.getElementById('back').onclick=back;
        const first=pages.find(item=>item.id==='\(startPageID.uuidString)');
        if(first)show(first.id,first.start,'instant',false);
        </script></body></html>
        """.utf8)
    }

    static func assets(page: DesignPage, colorVariables: [ColorVariable]? = nil,
                       selection: Set<UUID> = [], scales: [Double] = [1, 2, 3]) throws -> Data {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("OpenSketch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var document = DesignDocument(pages: [page])
        if let colorVariables { document.colorVariables = colorVariables }
        else { document = DesignDocument.snapshot(of: page) }
        let package = try delivery(document: document, pageID: page.id, selection: selection, scales: scales)
        let directory = root.appendingPathComponent("Assets")
        try package.write(to: directory, options: .atomic, originalContentsURL: nil)
        let archive = root.appendingPathComponent("Assets.zip")
        let zip = Process(); zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = directory; zip.arguments = ["-q", "-r", archive.path, "."]
        try zip.run(); zip.waitUntilExit()
        guard zip.terminationStatus == 0 else { throw EditorError.invalid("素材包压缩失败。") }
        return try Data(contentsOf: archive)
    }

    /// Build all files before the atomic write. UUID names avoid collisions.
    static func delivery(document: DesignDocument, pageID: UUID, selection: Set<UUID>, scales: [Double]) throws -> FileWrapper {
        _ = try DocumentCodec.encode(document)
        guard let page = document.pages.first(where: { $0.id == pageID }), !scales.isEmpty,
              scales.allSatisfy(ExportOptions.densities.contains) else { throw EditorError.invalid("导出区域或倍率无效。") }
        let nodes = SceneGeometry.traversal(in: page)
        guard selection.isSubset(of: Set(nodes.map(\.id))) else { throw EditorError.invalid("请选择当前页面中的有效图层。") }
        let targets = (selection.isEmpty ? nodes.filter { $0.isExportSlice || $0.kind == .frame } : nodes.filter { selection.contains($0.id) }).filter(\.isVisible)
        var files: [String: FileWrapper] = [:]
        var entries: [[String: Any]] = []
        var diagnostics: [String] = []
        var bytes = 0
        func add(_ name: String, _ data: Data) throws {
            bytes += data.count
            guard bytes <= 256 * 1024 * 1024 else { throw EditorError.invalid("交付包超过 256 MiB。") }
            files[name] = FileWrapper(regularFileWithContents: data)
        }
        guard targets.count <= 256 else { throw EditorError.invalid("批量导出最多支持 256 个对象。") }
        if !selection.isEmpty, targets.isEmpty { throw EditorError.invalid("请选择当前页面中的有效图层。") }
        let snapshots: [(UUID, ExportSnapshot)] = try targets.isEmpty
            ? [(page.id, ExportSnapshot.make(page: page, selection: [], scope: .page))]
            : targets.map { ($0.id, try ExportSnapshot.make(page: page, selection: [$0.id], scope: .selection)) }
        let densities = Set(scales).sorted()
        for (_, snapshot) in snapshots {
            for scale in densities { _ = try Exporter.pixelSize(bounds: snapshot.bounds, scale: scale) }
        }
        for (id, snapshot) in snapshots {
            let base = id.uuidString
            var names = [String]()
            var variants = [[String: Any]]()
            for scale in densities {
                let suffix = String(format: "%g", locale: Locale(identifier: "en_US_POSIX"), scale)
                let name = "\(base)@\(suffix)x.png"
                let pixels = try Exporter.pixelSize(bounds: snapshot.bounds, scale: scale)
                let png = try autoreleasepool { try Exporter.png(page: snapshot.page, bounds: snapshot.bounds, scale: scale) }
                try add(name, png)
                names.append(name)
                variants.append(["file": name, "scale": scale, "pixelWidth": Int(pixels.width),
                                 "pixelHeight": Int(pixels.height), "bytes": png.count])
            }
            let svg = base + ".svg"
            try add(svg, SVGExporter.data(page: snapshot.page, bounds: snapshot.bounds)); names.append(svg)
            entries.append(["id": base, "name": snapshot.name, "files": names, "variants": variants,
                            "x": snapshot.bounds.minX, "y": snapshot.bounds.minY,
                            "width": snapshot.bounds.width, "height": snapshot.bounds.height])
        }
        let fonts = Set(nodes.filter { $0.kind == .text }.map(\.fontName)).sorted()
        for font in fonts where NSFont(name: font, size: 12) == nil { diagnostics.append("Missing font: \(font)") }
        if !fonts.isEmpty { diagnostics.append("Fonts are referenced, not embedded. SVG text layout may differ from native rendering.") }
        var frameIDs = [UUID: Set<UUID>]()
        for node in nodes {
            guard let link = node.prototypeLink, link.goesBack != true else { continue }
            let target = document.pages.first { $0.id == link.targetPageID }
            if let target, link.targetFrameID != nil, frameIDs[target.id] == nil {
                frameIDs[target.id] = Set(PrototypeScene(target).frames.map { $0.node.id })
            }
            if target == nil || link.targetFrameID.map({ frameIDs[link.targetPageID]?.contains($0) != true }) == true {
                diagnostics.append("Missing prototype target for node: \(node.id.uuidString)")
            }
        }
        var tokens: [[String: Any]] = []
        var css = ":root {\n"
        for node in nodes {
            let key = "node-" + node.id.uuidString.lowercased()
            var token: [String: Any] = ["class": node.handoffClass, "id": node.id.uuidString, "name": node.name, "width": node.frame.width,
                                        "height": node.frame.height, "cornerRadius": node.style.cornerRadius,
                                        "fontName": node.fontName, "fontSize": node.fontSize, "kind": node.kind.rawValue,
                                        "parentID": document.parentID(of: node.id)?.uuidString ?? "", "x": node.frame.minX, "y": node.frame.minY]
            if let color = node.style.fill {
                let rgba = "rgba(\(Int(color.red * 255)),\(Int(color.green * 255)),\(Int(color.blue * 255)),\(color.alpha))"
                token["fill"] = rgba; css += "  --\(key)-fill: \(rgba);\n"
            }
            css += "  --\(key)-width: \(node.frame.width)px;\n  --\(key)-radius: \(node.style.cornerRadius)px;\n"
            if let stack = node.stackLayout { token["spacing"] = stack.spacing; css += "  --\(key)-spacing: \(stack.spacing)px;\n" }
            tokens.append(token)
        }
        css += "}\n"
        let manifest: [String: Any] = ["format": "org.opensketch.asset-package", "version": 1,
                                      "page": page.name, "assets": entries, "fonts": fonts,
                                      "tokens": tokens, "diagnostics": diagnostics]
        try add("manifest.json", JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]))
        try add("tokens.css", Data(css.utf8))
        try add("layers.css", Data(nodes.map(\.handoffCSS).joined(separator: "\n").utf8))
        try add("document.json", DocumentCodec.encode(document))
        try add("index.html", html(document: document, startPageID: pageID))
        return FileWrapper(directoryWithFileWrappers: files)
    }
}
