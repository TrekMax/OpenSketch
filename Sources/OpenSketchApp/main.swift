import AppKit
import OpenSketchUI

if CommandLine.arguments.dropFirst().first == CanvasPreviewWorker.argument {
    exit(CanvasPreviewWorker.run())
}

let app = NSApplication.shared
let controller = AppController()
app.delegate = controller
app.run()
