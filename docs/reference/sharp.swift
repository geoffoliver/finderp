import AppKit
// sharp IN OUT: undo 2x bilinear scaling, giving one pixel per classic pixel, values snapped when close to a multiple of 0x11.
let a = CommandLine.arguments
let cg = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: a[1])))!.cgImage!
let W = cg.width, H = cg.height, w = W/2, h = H/2
var b = [UInt8](repeating: 0, count: W*H*4)
CGContext(data:&b,width:W,height:H,bitsPerComponent:8,bytesPerRow:W*4,space:cg.colorSpace!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(cg,in:CGRect(x:0,y:0,width:W,height:H))
let o = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:h,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:w*4,bitsPerPixel:32)!
let out = o.bitmapData!
for c in 0..<3 {
  var obs = [Float](repeating:0,count:w*h)
  for y in 0..<h { for x in 0..<w { var t = 0; for (i,j) in [(0,0),(1,0),(0,1),(1,1)] { t += Int(b[((2*y+j)*W+2*x+i)*4+c]) }; obs[y*w+x] = Float(t)/4 } }
  var v = obs, m = v, n = v
  for _ in 0..<14 {
    for y in 0..<h { for x in 0..<w { m[y*w+x] = 0.75*v[y*w+x] + 0.125*(v[y*w+max(0,x-1)]+v[y*w+min(w-1,x+1)]) } }
    for y in 0..<h { for x in 0..<w { n[y*w+x] = 0.75*m[y*w+x] + 0.125*(m[max(0,y-1)*w+x]+m[min(h-1,y+1)*w+x]) } }
    for i in 0..<w*h { v[i] = min(255,max(0,v[i]+obs[i]-n[i])) }
  }
  for i in 0..<w*h { let r = (v[i]/17).rounded()*17; out[i*4+c] = UInt8(abs(r-v[i]) <= 3 ? r : v[i].rounded()); out[i*4+3] = 255 }
}
try! o.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:a[2]))
