// Rebuild the bundled artwork using macOS alone.
import AppKit

typealias RGB = SIMD3<Double>
let pi = Double.pi
func clamp(_ a: Double) -> Double { min(1, max(0, a)) }
func smooth(_ a: Double) -> Double { let t = clamp(a); return t * t * (3 - 2 * t) }
func mix(_ a: RGB, _ b: RGB, _ v: Double) -> RGB { a + (b - a) * clamp(v) }
func rgb(_ h: Int) -> RGB { RGB(Double(h >> 16), Double((h >> 8) & 255), Double(h & 255)) }
func rand(_ x: Int, _ y: Int) -> Double {
    var v: UInt64 = UInt64(truncatingIfNeeded: x &* 16807 &+ y &* 44731)
    v = (v ^ (v >> 30)) &* 0xbf58476d1ce4e5b9
    v = (v ^ (v >> 27)) &* 0x94d049bb133111eb
    return Double((v ^ (v >> 31)) & 0xffffff) / 16777216
}
func noise(_ x: Double, _ y: Double) -> Double {
    let i = Int(floor(x)), j = Int(floor(y))
    let a = smooth(x - Double(i)), b = smooth(y - Double(j))
    let l = rand(i,j) * (1-a) + rand(i+1,j) * a
    let r = rand(i,j+1) * (1-a) + rand(i+1,j+1) * a
    return l * (1-b) + r * b
}
func fbm(_ x: Double, _ y: Double, _ n: Int = 5) -> Double {
    var sum = 0.0, s = 0.52, k = 1.0
    for _ in 0..<n {
        sum += s * (noise(x*k,y*k)-0.5)
        s *= 0.52
        k *= 2.11
    }
    return sum
}
func ramp(_ v: Double, _ stops: [(Double,Int)]) -> RGB {
    var prior = stops[0]
    for pt in stops.dropFirst() {
        if v < pt.0 { return mix(rgb(prior.1),rgb(pt.1),(v-prior.0)/(pt.0-prior.0)) }
        prior = pt
    }
    return rgb(prior.1)
}
let sky = [(0.0,0x13253B),(0.23,0x535775),(0.37,0xC78074),(0.46,0xFFAB60),(0.565,0xFFE691),(0.64,0xDE745B)]
let mountains = [0xC47260,0x9D5360,0x6A4259,0x40334D,0x232538,0x111923]
func landscape(_ x: Double, _ y: Double, _ i: Int, _ j: Int) -> (RGB,Double) {
    let center = 0.619
    let horizon = 0.659
    let water = y > horizon
    let depth = max(y - horizon,0)
    let wave = fbm(x*21,y*500,3)
    let shimmer = noise(x*140,y*820)
    let dx = x - center + (water ? wave*(0.026+depth*0.24) : 0)
    let yy = water ? horizon - depth*0.65 + wave*0.03 : y
    let dy = yy - 0.421
    let radius = hypot(dx,dy)
    let cloud = fbm(x*3+2,yy*17,6)
    var c = ramp(yy + cloud*0.045,sky)
    c += RGB(75,44,10)*exp(-radius*radius*13)
    c += RGB(39,27,14)*smooth((cloud - 0.055)*5)*smooth(yy*3)
    if rand(i,j)>0.99952 && yy<0.26 { c += RGB(repeating: 82) }
    c = mix(c,mix(rgb(0xFFFFD7),rgb(0xFFF7A0),smooth((dy+0.074)*7)),smooth((0.077-radius)*700))
    if yy>0.27 {
        for z in 0..<6 {
            let f = Double(z)
            let ridge = fbm(x*(3.5+f*0.33)+44,10+f*16,9)
            let slope = abs(dx) * (0.21+0.065*f + (dx < 0 ? 0.052 : 0))
            let m = 0.535+0.037*f - slope + ridge*0.165 + 0.018*cos(x*12.0+f*2.8)
            if yy < m { continue }
            let fog = clamp((yy-m)*8.6 + noise(x*3,yy*10)*0.06)
            let striation = fbm((x+yy*0.6)*23,yy*8)
            c = rgb(mountains[z]) + RGB(42,26,14) * (fog + striation*0.45)
            c += RGB(86,47,17)*exp(-radius*radius*14) * (1-0.14*f)
        }
    }
    if water {
        c = mix(c,rgb(0x293049),0.20+depth*1.55)
        let glow = exp(-abs(dx)*(6.1+depth*3))
        c += RGB(73,22,4)*glow
        let ref = 0.20+0.44*glow+depth*0.3
        c += RGB(87,72,65)*(wave*ref)
        let foil = smooth((wave + shimmer*0.20 - 0.08 - abs(dx)*(4.6-depth*7))*7)
        c = mix(c,rgb(0xFFE293),foil)
        let bank = 0.79 + 0.36*x + fbm(x*4,99,8)*0.12
        if y>bank { c = rgb(0x0D151E) + RGB(repeating: 5)*wave }
    }
    c += RGB(repeating: (rand(j,i)-0.5)*12)
    return (c,1)
}
func vinyl(_ x:Double,_ y:Double,_ i:Int,_ j:Int) -> (RGB,Double) {
    let xx=x*2-1, yy=y*2-1, r=hypot(xx,yy), a=atan2(yy,xx)
    if r>=1 { return (RGB(repeating:0),0) }
    let shine = pow(abs(cos(a-0.93)),13) + pow(abs(cos(a+0.46)),5)*0.36
    let rings = 0.36*cos(603*r)+0.23*sin(916*r)+0.14*sin(211*r)+0.1*cos(547*r)
    var v = 15 + 56*shine + (15+25*shine)*rings + (rand(i,j)-0.5)*4
    if r>0.973 || r<0.377 || abs(r-0.63)<0.008 || abs(r-0.84)<0.007 || abs(r-0.49)<0.004 { v = 13 + 32*shine }
    if r>0.993 || abs(r-0.95)<0.003 || abs(r-0.368)<0.004 { v += 23 }
    var c = RGB(v,v+0.7,v+3.3)
    if r<0.336 {
        c = mix(rgb(0xEB8142),rgb(0xFFE297),0.52-yy*1.44)
        if abs(r-0.31)<0.003 || abs(r-0.173)<0.008 { c *= 0.86 }
        if r<0.037 { c = rgb(0x17171A) }
    }
    return (c,smooth((1-r)*400))
}
func icon(_ x:Double,_ y:Double,_ i:Int,_ j:Int) -> (RGB,Double) {
    let xx=x-0.5, yy=y-0.5
    let d = hypot(max(0,abs(xx)-0.23),max(0,abs(yy)-0.23))-0.172
    let shadow = hypot(max(0,abs(xx)-0.23),max(0,abs(yy-0.015)-0.23))-0.172
    if d>0 { return (rgb(0x100E0B),0.28*exp(-max(0,shadow)*100)) }
    var c = mix(rgb(0xFFF09F),rgb(0xF5A633),y)
    if d > -0.004 { c += RGB(repeating:19) }
    let r=hypot(xx,yy)
    if r<0.311 {
        let base = vinyl(xx/0.622+0.5,yy/0.622+0.5,i,j).0
        c = mix(base,rgb(0x1A191F),0.19)
        if r<0.198 { c = rgb(0x1A191F) }
        if abs(r-0.203)<0.0025 { c = rgb(0x454348) }
    }
    for k in -2...2 {
        let half = [0.037,0.083,0.122,0.069,0.027][k+2]
        if hypot(xx-Double(k)*0.060,max(abs(yy)-half,0)) < 0.0195 {
            c = mix(rgb(0xFFF49B),rgb(0xFFB43F),0.5+yy*3)
        }
    }
    return (c,1)
}
func draw(_ name:String, _ n:Int, _ paint:(Double,Double,Int,Int)->(RGB,Double)) throws {
    let b = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:n*4,bitsPerPixel:32)!
    let bytes = b.bitmapData!
    for j in 0..<n {
        for i in 0..<n {
            let (c,a) = paint((Double(i)+0.5)/Double(n),(Double(j)+0.5)/Double(n),i,j)
            let o = (j*n+i)*4
            for k in 0..<3 { bytes[o+k] = UInt8(clamp(c[k]/255)*255*a) }
            bytes[o+3] = UInt8(255*a)
        }
    }
    try b.representation(using:.png, properties:[:])!.write(to:URL(fileURLWithPath:name))
}

try draw("Resources/Dusk.png",900,landscape)
try draw("Resources/Vinyl.png",900,vinyl)
try draw(".build/Icon.png",1024,icon)
