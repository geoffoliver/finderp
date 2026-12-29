import AppKit
// px crop IMG X Y W H SCALE OUT [STEP]   px dump IMG X Y W H [STEP]   (coordinates in classic pixels; STEP = device pixels per classic pixel)
let a = CommandLine.arguments
let rep = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: a[2])))!
let n = a[3...6].map { Int($0)! }, step = Int(a.last!) ?? 2
let cg = rep.cgImage!
let W = cg.width, H = cg.height
var buf = [UInt8](repeating: 0, count: W*H*4)
let ctx = CGContext(data: &buf, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W*4, space: cg.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
func p(_ x: Int, _ y: Int) -> (UInt8,UInt8,UInt8) { let i = (min(H-1,y*step+step/2)*W + min(W-1,x*step+step/2))*4; return (buf[i],buf[i+1],buf[i+2]) }
if a[1] == "dump" {
  for y in n[1]..<(n[1]+n[3]) { print(String(format:"%4d ",y) + (n[0]..<(n[0]+n[2])).map { let c = p($0,y); return c.0==c.1 && c.1==c.2 ? String(format:"%02X",c.0) : String(format:"%02X%02X%02X",c.0,c.1,c.2) }.joined(separator:" ")) }
} else {
  let s = Int(a[7])!, w = n[2]*s, h = n[3]*s
  let o = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:h,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:w*4,bitsPerPixel:32)!
  for y in 0..<h { for x in 0..<w { let c = p(n[0]+x/s,n[1]+y/s), i=(y*w+x)*4; o.bitmapData![i]=c.0; o.bitmapData![i+1]=c.1; o.bitmapData![i+2]=c.2; o.bitmapData![i+3]=255 } }
  try! o.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:a[8]))
}
