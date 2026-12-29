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
// A quiet lake in celadon and indigo. Coordinates run from top to bottom.
private let sky = [(0.0,0x649E9F),(0.18,0x9CC4BC),(0.34,0xEBE4C8),(0.53,0xFFF0CA)]
private let paper = rgb(0xFFF5D7)
private let horizon = 0.642
private let moonX = 0.375

/// Silhouettes are sampled once per column. Small, octave-scaled irregularities
/// keep the edges of these much larger, deliberately composed shapes organic.
private struct Ridge {
    let ink: RGB
    let mist: RGB
    let shore: Double
    let height: [Double]
    init(_ dark: Int, _ light: Int, _ waterline: Double, _ seed: Double, _ points: [Double]) {
        ink = rgb(dark)
        mist = rgb(light)
        shore = waterline
        let n = 2048
        height = (0...n).map { i in
            let x = Double(i)/Double(n)
            let t = x*Double(points.count-1)
            let k = min(points.count-2,Int(t))
            let f = t-Double(k)
            let a = points[max(0,k-1)], b = points[k]
            let c = points[k+1], d = points[min(k+2,points.count-1)]
            let u = b + f*(0.5*(c-a) + f*((a-2.5*b+2*c-0.5*d) + f*(1.5*(b-c)+0.5*(d-a))))
            let rough = 0.074*fbm(x*13+seed,seed,8) + 0.009*fbm(x*159,seed*2,4)
            return u+rough
        }
    }
    func edge(_ x: Double) -> Double {
        let pos = clamp(x)*Double(height.count-1)
        let i = min(Int(pos),height.count-2)
        return height[i] + (pos-Double(i))*(height[i+1]-height[i])
    }
}
private let hills = [
    Ridge(0x86ACA2,0xF3E7CB,0.629,3, [0.409,0.37,0.396,0.432,0.45,0.407,0.415,0.366,0.31,0.337,0.273,0.368,0.313]),
    Ridge(0x608F8D,0xE3DFC1,0.634,7, [0.265,0.323,0.393,0.401,0.453,0.494,0.48,0.437,0.486,0.391,0.434,0.395,0.324]),
    Ridge(0x3F8281,0xD2DFC4,0.641,9, [0.572,0.515,0.482,0.497,0.555,0.512,0.465,0.47,0.396,0.42,0.345,0.304,0.317]),
    Ridge(0x286A6B,0xC0D5BE,0.645,11,[0.343,0.366,0.424,0.487,0.50,0.568,0.595,0.547,0.534,0.511,0.476,0.423,0.468]),
    Ridge(0x175B5B,0x92BCAA,0.650,21,[0.434,0.478,0.523,0.56,0.606,0.663,0.676,0.582,0.542,0.453,0.445,0.429,0.394]),
    Ridge(0x0F4648,0x59958B,0.666,5, [0.488,0.535,0.572,0.621,0.644,0.697,0.746,0.695,0.649,0.578,0.515,0.545,0.492]),
    Ridge(0x0C363D,0x285F5D,0.695,53,[0.575,0.607,0.641,0.684,0.706,0.744,0.787,0.786,0.74,0.689,0.625,0.548,0.483])
]

private func land(_ x: Double, _ y: Double) -> RGB {
    let clouds = fbm(x*2.7+3,y*16,5)
    var c = ramp(y+clouds*0.045,sky)
    let dx = x-moonX, dy = y-0.254
    let r = hypot(dx,dy)
    c += RGB(28,12,2)*exp(-r*r*21)
    let moon = mix(rgb(0xFFFBD9),rgb(0xFFDE9D),smooth((dy+0.10)*4))
    c = mix(c,moon,smooth((0.123-r)*750))
    let haze = smooth((clouds-0.12)*5)*smooth((y-0.07)*5)
    c = mix(c,paper,haze*0.30)
    if y>0.225 {
        let strata = fbm(x*4,y*32+1,4)
        let folds = fbm(x*24+sin(y*9)*2,y*7,6)
        for (n,hill) in hills.enumerated() {
            let edge = hill.edge(x)
            if y < edge || y > hill.shore { continue }
            let f = Double(n)
            let low = y-edge
            let mist = smooth((low+strata*0.043) * (6.1-0.24*f))
            c = mix(hill.ink,hill.mist,mist*0.70)
            c += RGB(15,17,12)*(folds+strata)
            c = mix(c,paper,exp(-abs(dx)*6)*(0.32-0.048*f))
            c = mix(c,paper,smooth((strata+low-0.16)*4)*(0.46-0.075*f))
        }
    }
    return c
}

// A few ink strokes over the sky, and a single cream sail over the water.
private func bird(_ x: Double, _ y: Double, _ width: Double, _ tilt: Double) -> Double {
    let u = x/width
    guard abs(u) < 1 else { return 0 }
    let t = abs(u)
    let v = y/width + tilt*u
    let arc = 0.63*t - 0.36*t*t
    return smooth((0.103*(1-t)-abs(v+arc))*22)
}

private func boat(_ x: Double, _ y: Double, _ scene: RGB) -> RGB {
    let u = x-0.604
    let t = y-0.806
    let water = t > 0
    guard abs(u)<0.07, t > -0.122 else { return scene }
    let v = water ? t*1.31 : -t
    let wake = water ? fbm(x*21,y*631,3) : 0.0
    let dx = u+wake*(0.03+t*0.31)
    let ink = rgb(0x0C3138)
    let shade = rgb(0xE29B68)
    var color: RGB
    let foot = 0.013+2.3*dx*dx
    if dx > -0.046 && dx < 0.039 && v < foot && v > max(0,0.57*abs(dx)-0.013) {
        color = ink
    } else if abs(dx)<0.0013 && v < 0.115 {
        color = ink
    } else if v>0.022 && v<0.107 && dx < -0.002 && dx > -0.004-(0.107-v)*0.37 {
        color = paper
    } else if v>0.022 && v<0.097 && dx > 0.002 && dx < 0.003+(0.097-v)*0.21 {
        color = mix(shade,paper,0.23)
    } else {
        return scene
    }
    return water ? mix(scene,color,0.46+1.35*wake-3.5*t) : color
}

private func lake(_ x: Double,_ y: Double) -> RGB {
    let depth = y-horizon
    let wave = fbm(x*18,y*451,3)
    let slice = noise(x*77+12,y*786)
    let dx = x-moonX+(wave+0.10*(slice-0.5))*(depth*0.46+0.020)
    let reflection = land(dx+moonX,horizon-depth*0.70+wave*(0.025+depth*0.12))
    let tint = mix(rgb(0xCCE2CA),rgb(0x1F6669),smooth(depth*3))
    var c = mix(reflection,tint,0.42+depth)
    let light = exp(-abs(dx)*6.3)
    c = mix(c,rgb(0xFFDB96),light*0.36)
    c += RGB(51,51,41)*(wave*(0.36+light))
    let glitter = smooth((wave+slice*0.16-abs(dx)*3.8-0.013)*13)
    c = mix(c,paper,glitter)
    let glint = smooth((wave+slice*0.25-0.36)*13)*0.34
    c = mix(c,paper,glint)
    return c
}

private let nearBank = Ridge(0x091F29,0x173F43,1,4,[0.93,0.988,1.02,1.07,1.09,1.10,1.07,1.03,0.996,0.949,0.904,0.839,0.765])
private func landscape(_ x: Double, _ y: Double, _ i: Int, _ j: Int) -> (RGB,Double) {
    var c = y < horizon ? land(x,y) : lake(x,y)
    if y >= horizon {
        if hills.suffix(4).contains(where:{ y <= $0.shore && y >= $0.edge(x) }) {
            c = land(x,y)
        }
        c = boat(x,y,c)
        if y>nearBank.edge(x) {
            c = mix(nearBank.ink,nearBank.mist,0.5+fbm(x*22,y*15,6))
        }
    } else if y>0.14 && y<0.31 && x>0.51 {
        let birds = bird(x-0.613,y-0.231,0.022,0.16)
                  + bird(x-0.688,y-0.190,0.015,-0.10)
                  + bird(x-0.733,y-0.239,0.012,0.25)
        c = mix(c,rgb(0x214949),birds)
    }
    let grain = (rand(j,i)+rand(i,j+225)-1)*13
    c += RGB(repeating:grain+fbm(x*90,y*90,3)*7)
    return (c,1)
}

private func vinyl(_ x:Double,_ y:Double,_ i:Int,_ j:Int) -> (RGB,Double) {
    let xx=x*2-1, yy=y*2-1, r=hypot(xx,yy), a=atan2(yy,xx)
    if r>=1 { return (.zero,0) }
    let shine = pow(abs(cos(a-0.93)),13) + pow(abs(cos(a+0.46)),5)*0.36
    let rings = 0.36*cos(603*r)+0.23*sin(916*r)+0.14*sin(211*r)+0.1*cos(547*r)
    var v = 15 + 56*shine + (15+25*shine)*rings + (rand(i,j)-0.5)*4
    if r>0.973 || r<0.377 || abs(r-0.63)<0.008 || abs(r-0.84)<0.007 || abs(r-0.49)<0.004 { v = 13 + 32*shine }
    if r>0.993 || abs(r-0.95)<0.003 || abs(r-0.368)<0.004 { v += 23 }
    var c = RGB(v,v+4,v+4)
    if r<0.336 {
        c = mix(rgb(0x5BABA0),rgb(0xF8E9BA),0.52-yy*1.44)
        if abs(r-0.31)<0.003 || abs(r-0.173)<0.008 { c *= 0.86 }
        if r<0.037 { c = rgb(0x101F24) }
    }
    return (c,smooth((1-r)*400))
}

private func icon(_ x:Double,_ y:Double,_ i:Int,_ j:Int) -> (RGB,Double) {
    let xx=x-0.5, yy=y-0.5
    let d = hypot(max(0,abs(xx)-0.225),max(0,abs(yy)-0.225))-0.177
    let shadow = hypot(max(0,abs(xx)-0.225),max(0,abs(yy-0.014)-0.225))-0.177
    if d>0 { return (rgb(0x061614),0.22*exp(-max(0,shadow)*99)) }
    var c = mix(rgb(0x2A9484),rgb(0x053837),smooth(y+xx*0.17))
    c += RGB(47,34,23)*exp(-hypot(xx+0.24,yy+0.32)*4)
    c += RGB(repeating:36*smooth((d+0.007)*142)*(1-y))
    let r = hypot(xx,yy)
    let a = atan2(yy,xx)
    let shine = pow(abs(cos(a+0.66)),9) + pow(abs(cos(a-1.20)),22)*0.45
    let groove = 0.5+0.5*cos((r-0.2)*266)
    c *= 1-0.40*exp(-max(0,r-0.311)*60)*smooth((r-0.304)*95)
    if r < 0.31 {
        c = mix(rgb(0x183F40),rgb(0x051E21),smooth(y*1.75-0.26))
        if r>0.209 {
            c += RGB(87,120,103)*(shine*0.56+groove*0.13)
        }
        if abs(r-0.209)<0.003 || abs(r-0.307)<0.002 {
            c += RGB(64,118,107)*(0.46+shine*0.4)
        }
    }
    for k in -2...2 {
        let half = [0.038,0.087,0.127,0.079,0.028][k+2]
        let dist = hypot(xx-Double(k)*0.067,max(abs(yy)-half,0))-0.023
        c = mix(c,mix(rgb(0xFFFBE8),rgb(0xA7F4D5),0.5+yy*3),smooth(-dist*768))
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

try draw("Resources/Dusk.png",1024,landscape)
try draw("Resources/Vinyl.png",900,vinyl)
try draw(".build/Icon.png",1024,icon)
