import AppKit
import PrivateSearchCore

/// `--snapshot <folder>` saves pictures of this app's own window for the project page, then quits.
/// The window draws itself into a bitmap, so no screen recording permission is involved.
@MainActor
enum Snapshot {
    static func runIfAsked(_ model: AppModel) async {
        let arguments = CommandLine.arguments
        guard let i = arguments.firstIndex(of: "--snapshot"), i + 1 < arguments.count else { return }
        let output = URL(fileURLWithPath: arguments[i + 1])

        while model.isIndexing { try? await Task.sleep(for: .milliseconds(200)) }
        if model.folders.isEmpty {
            await save("empty", dark: false, to: output)
        } else {
            let scenes: [(String, SearchMode, String, Bool)] = [
                ("keyword", .combined, "security deposit notice", false),
                ("meaning", .vector, "why plants make the air we breathe", true),
                ("image", .combined, "price of an oat latte", false),
            ]
            for (name, mode, query, dark) in scenes {
                model.selection = nil
                model.mode = mode
                model.query = query
                await save(name, dark: dark, to: output)
            }
        }
        NSApp.terminate(nil)
    }

    private static func save(_ name: String, dark: Bool, to folder: URL) async {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        NSApp.activate()
        NSApp.windows.first(where: \.isVisible)?.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .seconds(3))  // let the search and thumbnails finish
        guard let window = NSApp.windows.first(where: \.isVisible),
              let view = window.contentView?.superview,  // includes the title bar
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return print("no window to capture") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        do {
            // Sidebar text comes out black on dark when drawn this way, so the dark picture leaves
            // the sidebar out instead of showing something the app does not look like.
            let picture = dark ? detailPane(of: bitmap, width: view.bounds.width) : withSidebar(of: view, over: bitmap)
            try picture?.representation(using: .png, properties: [:])?
                .write(to: folder.appendingPathComponent("\(name).png"))
        } catch {
            print("could not save \(name): \(error)")
        }
    }

    /// The sidebar sits on a glass material that stays blank when the whole window is drawn. Its real
    /// contents are drawn a second time on their own and placed over that blank area, on a flat colour.
    private static func withSidebar(of root: NSView, over window: NSBitmapImageRep) -> NSBitmapImageRep? {
        func find(_ view: NSView) -> NSView? {
            if String(describing: type(of: view)).contains("GlassEffectView") { return view }
            return view.subviews.lazy.compactMap(find).first
        }
        guard let glass = find(root), let base = window.cgImage,
              let canvas = CGContext(
                data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return window }
        let whole = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        // The sidebar's margin is see-through in the bitmap; back it with the window colour.
        root.effectiveAppearance.performAsCurrentDrawingAppearance {
            canvas.setFillColor(NSColor.windowBackgroundColor.cgColor)
            canvas.fill(whole)
        }
        canvas.draw(base, in: whole)
        // From here on, work in the window's points with the origin at the bottom left.
        canvas.scaleBy(x: CGFloat(base.width) / root.bounds.width, y: CGFloat(base.height) / root.bounds.height)
        func place(_ view: NSView) -> CGRect {
            var frame = view.convert(view.bounds, to: root)
            if root.isFlipped { frame.origin.y = root.bounds.height - frame.maxY }
            return frame
        }
        root.effectiveAppearance.performAsCurrentDrawingAppearance {
            canvas.setFillColor(NSColor.windowBackgroundColor.cgColor)
            canvas.fill(place(glass))
        }
        // The status area is part of the hosting view; the folder rows need drawing on their own.
        func draw(_ view: NSView) {
            let name = String(describing: type(of: view))
            if name.hasPrefix("NSHostingView") || name.contains("OutlineListView"),
               let part = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: part)
                if let image = part.cgImage { canvas.draw(image, in: place(view)) }
            }
            view.subviews.forEach(draw)
        }
        root.effectiveAppearance.performAsCurrentDrawingAppearance { draw(glass) }
        // The window's outer margin has only shadow in it, which comes out black; trim it off.
        let inner = whole.insetBy(dx: 16, dy: 16)
        return canvas.makeImage()?.cropping(to: inner).map(NSBitmapImageRep.init(cgImage:))
    }

    private static func detailPane(of window: NSBitmapImageRep, width: CGFloat) -> NSBitmapImageRep? {
        guard let image = window.cgImage else { return nil }
        let sidebar = Int(248 / width * CGFloat(image.width))  // the sidebar's ideal width plus its inset
        let rest = CGRect(x: sidebar, y: 0, width: image.width - sidebar, height: image.height)
        return image.cropping(to: rest).map(NSBitmapImageRep.init(cgImage:))
    }
}
