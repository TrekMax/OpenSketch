import AppKit
import OpenSketchCore

@MainActor enum M3PackageExporter {
    static func html(page: DesignPage, bounds: CGRect) throws -> Data {
        try html(document: DesignDocument(pages: [page]), startPageID: page.id, bounds: [page.id: bounds])
    }

    static func html(document: DesignDocument, startPageID: UUID, bounds: [UUID: CGRect] = [:]) throws -> Data {
        struct Link: Encodable { var node: String; var target: String; var transition: String }
        struct Page: Encodable { var id: String; var name: String; var svg: String; var links: [Link] }
        let pages = try document.pages.map { page in
            Page(id: page.id.uuidString, name: page.name,
                 svg: try SVGExporter.data(page: page, bounds: bounds[page.id] ?? CGRect(origin: .zero, size: page.size)).base64EncodedString(),
                 links: SceneGeometry.traversal(in: page).compactMap { node in
                    guard let link = node.prototypeLink, document.pages.contains(where: { $0.id == link.targetPageID }) else { return nil }
                    return Link(node: node.id.uuidString, target: link.targetPageID.uuidString, transition: link.transition.rawValue)
                 })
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
        function show(id,transition='instant',remember=true){const p=pages.find(p=>p.id===id);if(!p)return;if(current&&remember)history.push(current);current=id;select.value=id;
          const xml=new DOMParser().parseFromString(decode(p.svg),'image/svg+xml');view.replaceChildren(document.importNode(xml.documentElement,true));view.className=transition==='fade'?'fade':'';view.scrollTop=0;
          for(const link of p.links){const node=view.querySelector('[data-node-id="'+link.node+'"]');if(!node)continue;node.setAttribute('role','link');node.setAttribute('tabindex','0');node.setAttribute('aria-label',pages.find(p=>p.id===link.target)?.name||'Page');const go=e=>{e.stopPropagation();show(link.target,link.transition)};node.addEventListener('click',go);node.addEventListener('keydown',e=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();go(e)}})}
        }
        select.onchange=()=>show(select.value);document.getElementById('back').onclick=()=>{const id=history.pop();if(id)show(id,'instant',false)};
        show('\(startPageID.uuidString)', 'instant', false);
        </script></body></html>
        """.utf8)
    }

    static func assets(page: DesignPage, colorVariables: [ColorVariable]? = nil) throws -> Data {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("OpenSketch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var document = DesignDocument(pages: [page])
        if let colorVariables { document.colorVariables = colorVariables }
        else { document = DesignDocument.snapshot(of: page) }
        let package = try delivery(document: document, pageID: page.id, selection: [], scales: [1, 2, 3])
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
              scales.allSatisfy({ [1.0, 2.0, 3.0].contains($0) }) else { throw EditorError.invalid("导出区域或倍率无效。") }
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
        let snapshots: [(UUID, ExportSnapshot)] = try targets.isEmpty
            ? [(page.id, ExportSnapshot.make(page: page, selection: [], scope: .page))]
            : targets.map { ($0.id, try ExportSnapshot.make(page: page, selection: [$0.id], scope: .selection)) }
        guard snapshots.count <= 256 else { throw EditorError.invalid("批量导出最多支持 256 个对象。") }
        for (id, snapshot) in snapshots {
            let base = id.uuidString
            var names = [String]()
            for scale in Set(scales).sorted() {
                let name = "\(base)@\(Int(scale))x.png"
                try add(name, Exporter.png(page: snapshot.page, bounds: snapshot.bounds, scale: scale)); names.append(name)
            }
            let svg = base + ".svg"
            try add(svg, SVGExporter.data(page: snapshot.page, bounds: snapshot.bounds)); names.append(svg)
            entries.append(["id": base, "name": snapshot.name, "files": names,
                            "width": snapshot.bounds.width, "height": snapshot.bounds.height])
        }
        let fonts = Set(nodes.filter { $0.kind == .text }.map(\.fontName)).sorted()
        for font in fonts where NSFont(name: font, size: 12) == nil { diagnostics.append("Missing font: \(font)") }
        if !fonts.isEmpty { diagnostics.append("Fonts are referenced, not embedded. SVG text layout may differ from native rendering.") }
        for node in nodes {
            if let link = node.prototypeLink, !document.pages.contains(where: { $0.id == link.targetPageID }) {
                diagnostics.append("Missing prototype target for node: \(node.id.uuidString)")
            }
        }
        var tokens: [[String: Any]] = []
        var css = ":root {\n"
        for node in nodes {
            let key = "node-" + node.id.uuidString.lowercased()
            var token: [String: Any] = ["id": node.id.uuidString, "name": node.name, "width": node.frame.width,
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
        try add("document.json", DocumentCodec.encode(document))
        try add("index.html", html(document: document, startPageID: pageID))
        return FileWrapper(directoryWithFileWrappers: files)
    }
}
