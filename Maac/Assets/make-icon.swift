import AppKit

let destination = CommandLine.arguments[1]
let size = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()

let bounds = NSRect(x: 0, y: 0, width: size, height: size)
let background = NSBezierPath(roundedRect: bounds.insetBy(dx: 56, dy: 56), xRadius: 215, yRadius: 215)
let gradient = NSGradient(starting: NSColor(srgbRed: 0.13, green: 0.61, blue: 0.84, alpha: 1),
                          ending: NSColor(srgbRed: 0.43, green: 0.27, blue: 0.78, alpha: 1))!
gradient.draw(in: background, angle: -45)

NSColor.white.withAlphaComponent(0.96).setFill()
for row in 0..<3 {
    for column in 0..<3 {
        let x = 225 + column * 214
        let y = 225 + row * 214
        let square = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: 146, height: 146),
                                  xRadius: 34, yRadius: 34)
        square.fill()
    }
}
image.unlockFocus()

let representation = NSBitmapImageRep(data: image.tiffRepresentation!)!
let data = representation.representation(using: .png, properties: [:])!
try data.write(to: URL(fileURLWithPath: destination))
