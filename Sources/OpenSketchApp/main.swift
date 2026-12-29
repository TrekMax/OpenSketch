import AppKit
import OpenSketchUI

if CommandLine.arguments.dropFirst().first == CanvasPreviewWorker.argument {
    exit(CanvasPreviewWorker.run())
}

if CommandLine.arguments.dropFirst().first == CanvasTileService.argument {
    exit(CanvasTileService.run())
}

let app = NSApplication.shared
let controller = AppController()
app.delegate = controller
app.run()
