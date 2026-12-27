import AppKit
import SwiftUI
@main struct Icon {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        guard let photo = NSImage(contentsOfFile:"Assets/white.png") else { exit(1) }
        let icon = ZStack {
            RoundedRectangle(cornerRadius:44,style:.continuous)
                .fill(Color.white)
                .frame(width:210,height:210)
                .shadow(color:.black.opacity(0.25),radius:5,y:4)
            Image(nsImage:photo).resizable().interpolation(.high).scaledToFit()
                .frame(width:168,height:168).shadow(color:.black.opacity(0.26),radius:5,y:6)
        }.frame(width:256,height:256)
        let renderer = ImageRenderer(content:icon)
        renderer.scale=4
        guard let cg=renderer.cgImage else {exit(1)}
        try NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/icon.png"))
    }
}
