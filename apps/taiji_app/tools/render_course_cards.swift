// Run from apps/taiji_app with an empty output directory. No video or photos are read.
import AppKit

struct Course: Decodable {
    let number: Int
    let title: String
    let short_title: String?
    let category: String
}

let palettes = [
    "零基础":   [0xf2ecd8, 0x9ebdaa, 0x1d5148, 0xd16945],
    "陈式基础": [0xf6ead3, 0xc4aa88, 0x684132, 0xa84228],
    "套路教学": [0xeaf0ee, 0x94b7bd, 0x183b4a, 0xca654c],
    "专项练习": [0xf2eee2, 0x9bad99, 0x264637, 0xb14a2c]
]

func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func card(_ course: Course) -> Data {
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 768, pixelsHigh: 432,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    let colors = palettes[course.category]!
    let ink = rgb(colors[2])
    let paper = rgb(colors[0])
    let accent = rgb(colors[3])
    let phase = CGFloat(course.number) * 1.13
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)!
    let bounds = NSRect(x: 0, y: 0, width: 768, height: 432)
    NSGradient(starting: paper, ending: paper.blended(withFraction: 0.34, of: .white)!)!
        .draw(in: bounds, angle: 75)

    let sun = NSRect(x: 548 + 34 * sin(phase), y: 193 + 15 * cos(phase), width: 112, height: 112)
    accent.withAlphaComponent(0.86).setFill()
    NSBezierPath(ovalIn: sun).fill()
    accent.withAlphaComponent(0.23).setStroke()
    NSBezierPath(ovalIn: sun.insetBy(dx: -9, dy: -9)).stroke()

    // Rolling ridgelines use the course number as a stable phase.
    for layer in 0..<5 {
        let distance = CGFloat(layer)
        let path = NSBezierPath()
        path.move(to: .zero)
        for px in stride(from: 0, through: 768, by: 2) {
            let x = CGFloat(px)
            let p = phase + 2.1 * distance
            let ridge = 29 * sin(x * 0.010 + p) + 13 * cos(x * 0.025 - p)
            let texture = 3.5 * sin(x * 0.072 + p) + 1.2 * cos(x * 0.187 + phase)
            let rise = 117 * pow(x / 768, 2.25) * (1 - distance * 0.16)
            let height = 117 - 24 * distance + rise + ridge * (0.53 + x / 1550) + texture
            path.line(to: NSPoint(x: x, y: max(0, height)))
        }
        path.line(to: NSPoint(x: 768, y: 0))
        path.close()
        let top = rgb(colors[1]).blended(withFraction: distance * 0.20, of: ink)!
        let bottom = top.blended(withFraction: 0.66 - distance * 0.125, of: paper)!
        NSGradient(starting: bottom, ending: top.withAlphaComponent(0.6 + distance * 0.10))!
            .draw(in: path, angle: 90)
    }

    func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ font: NSFont, _ color: NSColor, _ width: CGFloat) {
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let measured = (text as NSString).size(withAttributes: attrs).width
        if measured > width {
            attrs[.font] = NSFont(descriptor: font.fontDescriptor, size: font.pointSize * width / measured)
        }
        (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attrs)
    }

    let id = String(format: "%03d", course.number)
    label(id, 54, 331, .monospacedDigitSystemFont(ofSize: 27, weight: .medium), accent, 72)
    accent.withAlphaComponent(0.78).setFill()
    NSRect(x: 129, y: 346, width: 41, height: 1.5).fill()
    label(course.category, 186, 330, .systemFont(ofSize: 24, weight: .medium), ink, 170)
    let font = NSFont(name: "Songti SC Bold", size: 66) ?? .systemFont(ofSize: 62, weight: .semibold)
    let title = course.short_title ?? course.title
    let pieces = title.count > 8 ? [String(title.prefix((title.count + 1) / 2)),
                                    String(title.dropFirst((title.count + 1) / 2))] : [title]
    for (line, piece) in pieces.enumerated() {
        let y = pieces.count == 1 ? CGFloat(206) : CGFloat(241 - line * 68)
        label(piece, 50, y, font, ink, 438)
    }
    NSGraphicsContext.restoreGraphicsState()
    let bytes = [UInt8](image.representation(using: .jpeg, properties: [.compressionFactor: 0.90])!)
    // AppKit emits EXIF and IPTC by default. Keep image, color and density data only.
    var jpeg = Data(bytes.prefix(2))
    var offset = 2
    while offset + 4 <= bytes.count && bytes[offset] == 0xff {
        let marker = bytes[offset + 1]
        if marker == 0xda || marker == 0xd9 { break }
        let length = Int(bytes[offset + 2]) * 256 + Int(bytes[offset + 3])
        let end = offset + 2 + length
        precondition(length >= 2 && end <= bytes.count)
        if marker != 0xe1 && marker != 0xed && marker != 0xfe {
            jpeg.append(contentsOf: bytes[offset..<end])
        }
        offset = end
    }
    jpeg.append(contentsOf: bytes[offset...])
    return jpeg
}

guard CommandLine.arguments.count == 2 else {
    throw NSError(domain: "Pass a new output directory", code: 1)
}
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let catalog = URL(fileURLWithPath: "assets/videos/catalog.json")
let courses = try JSONDecoder().decode([Course].self, from: Data(contentsOf: catalog))
let fs = FileManager.default
if !fs.fileExists(atPath: output.path) {
    try fs.createDirectory(at: output, withIntermediateDirectories: true)
}
guard try fs.contentsOfDirectory(atPath: output.path).isEmpty else {
    throw NSError(domain: "Choose an empty directory", code: 2)
}
for course in courses {
    try autoreleasepool {
        let path = output.appendingPathComponent(String(format: "%03d.jpg", course.number))
        try card(course).write(to: path, options: .withoutOverwriting)
    }
}
print("Rendered \(courses.count) course cards")
