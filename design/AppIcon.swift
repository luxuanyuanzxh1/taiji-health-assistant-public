import AppKit
import Foundation
let directory=URL(fileURLWithPath:CommandLine.arguments[1])
let json=try JSONSerialization.jsonObject(with:Data(contentsOf:directory.appendingPathComponent("Contents.json"))) as! [String:Any]
let rows=json["images"] as! [[String:String]]
var generated=Set<String>()
for item in rows {
  guard let file=item["filename"],generated.insert(file).inserted else {continue}
  let size=Int(Double(item["size"]!.split(separator:"x")[0])! * Double(item["scale"]!.dropLast())!)
  let ctx=CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:size*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
  ctx.scaleBy(x:CGFloat(size)/1024,y:CGFloat(size)/1024)
  let cream=CGColor(red:247/255,green:245/255,blue:237/255,alpha:1), green=CGColor(red:37/255,green:61/255,blue:50/255,alpha:1)
  ctx.setFillColor(cream);ctx.fill(CGRect(x:0,y:0,width:1024,height:1024))
  ctx.setStrokeColor(CGColor(red:180/255,green:142/255,blue:78/255,alpha:1));ctx.setLineWidth(6);ctx.strokeEllipse(in:CGRect(x:80,y:80,width:864,height:864))
  ctx.setFillColor(green);ctx.fillEllipse(in:CGRect(x:112,y:112,width:800,height:800))
  ctx.move(to:CGPoint(x:512,y:912));ctx.addCurve(to:CGPoint(x:112,y:512),control1:CGPoint(x:291,y:912),control2:CGPoint(x:112,y:733));ctx.addCurve(to:CGPoint(x:512,y:112),control1:CGPoint(x:112,y:291),control2:CGPoint(x:291,y:112));ctx.addCurve(to:CGPoint(x:512,y:512),control1:CGPoint(x:779,y:112),control2:CGPoint(x:779,y:512));ctx.addCurve(to:CGPoint(x:512,y:912),control1:CGPoint(x:245,y:512),control2:CGPoint(x:245,y:912));ctx.closePath();ctx.setFillColor(cream);ctx.fillPath()
  ctx.setFillColor(green);ctx.fillEllipse(in:CGRect(x:467,y:667,width:90,height:90));ctx.setFillColor(cream);ctx.fillEllipse(in:CGRect(x:467,y:267,width:90,height:90))
  let rep=NSBitmapImageRep(cgImage:ctx.makeImage()!)
  try rep.representation(using:.png,properties:[:])!.write(to:directory.appendingPathComponent(file))
}
print("Generated original Taiji icon sizes: \(generated.count)")
