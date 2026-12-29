import AppKit

// Run from apps/taiji_app. Xcode applies the icon's rounded system mask.
let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .appendingPathComponent("../ios/Runner/Assets.xcassets/AppIcon.appiconset")
let manifest = try JSONSerialization.jsonObject(
  with: Data(contentsOf: assets.appendingPathComponent("Contents.json"))
) as! [String: Any]
let entries = manifest["images"] as! [[String: String]]
var generated = Set<String>()
for entry in entries {
  guard let filename = entry["filename"], generated.insert(filename).inserted else { continue }
  let points = Double(entry["size"]!.split(separator: "x")[0])!
  let scale = Double(entry["scale"]!.dropLast())!
  let pixels = Int(points * scale)
  let context = CGContext(data: nil, width: pixels, height: pixels,
    bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
  context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
  context.setFillColor(NSColor.white.cgColor)
  context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
  let disc = CGRect(x: 140, y: 140, width: 744, height: 744)
  context.setFillColor(NSColor.black.cgColor)
  context.fillEllipse(in: disc)
  context.saveGState()
  context.addEllipse(in: disc)
  context.clip()
  context.setFillColor(NSColor.white.cgColor)
  context.fill(CGRect(x: 512, y: 140, width: 372, height: 744))
  context.restoreGState()
  context.setFillColor(NSColor.black.cgColor)
  context.fillEllipse(in: CGRect(x: 326, y: 512, width: 372, height: 372))
  context.setFillColor(NSColor.white.cgColor)
  context.fillEllipse(in: CGRect(x: 326, y: 140, width: 372, height: 372))
  context.fillEllipse(in: CGRect(x: 454, y: 640, width: 116, height: 116))
  context.setFillColor(NSColor.black.cgColor)
  context.fillEllipse(in: CGRect(x: 454, y: 268, width: 116, height: 116))
  context.setStrokeColor(NSColor.black.cgColor)
  context.setLineWidth(4)
  context.strokeEllipse(in: disc.insetBy(dx: 2, dy: 2))
  let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
  try bitmap.representation(using: .png, properties: [:])!
    .write(to: assets.appendingPathComponent(filename))
}
print("Generated \(generated.count) black-and-white Taiji app icons.")
