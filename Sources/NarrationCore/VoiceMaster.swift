import Foundation

/// Mono dialogue mastering. K-weighted gated loudness; guard peak with a short
/// block lookahead envelope and a conservative between-sample estimate.
enum VoiceMaster {
    struct Biquad {
        let b0:Double,b1:Double,b2:Double,a1:Double,a2:Double
        var z1=0.0,z2=0.0
        mutating func process(_ x:Double)->Double {
            let y=b0*x+z1
            z1=b1*x-a1*y+z2; z2=b2*x-a2*y
            return y
        }
    }
    private static func filters(_ rate:Int)->(Biquad,Biquad) {
        let k=tan(Double.pi*1681.9744509555/Double(rate)), q=0.70717523695542
        let v=pow(10.0,3.999843853973347/20), mid=pow(v,0.4996667741545416)
        let aa=1+k/q+k*k
        let shelf=Biquad(b0:(v+mid*k/q+k*k)/aa,b1:2*(k*k-v)/aa,
                         b2:(v-mid*k/q+k*k)/aa,a1:2*(k*k-1)/aa,a2:(1-k/q+k*k)/aa)
        let t=tan(Double.pi*38.135470876/Double(rate)), r=0.5003270373238773, z=1+t/r+t*t
        let hp=Biquad(b0:1,b1:-2,b2:1,a1:2*(t*t-1)/z,a2:(1-t/r+t*t)/z)
        return (shelf,hp)
    }
    static func loudness(_ audio:[Float],rate:Int)->Double {
        guard !audio.isEmpty else { return -.infinity }
        var (shelf,hp)=filters(rate)
        let hop=max(1,rate/10)
        var blocks=[Double](), powers=[Double](), total=0.0,n=0
        for x in audio {
            let y=hp.process(shelf.process(Double(x)))
            total += y*y; n+=1
            if n==hop {
                powers.append(total/Double(n))
                if powers.count>=4 { blocks.append(powers.suffix(4).reduce(0,+)/4) }
                if powers.count>4 { powers.removeFirst() }
                n=0; total=0
            }
        }
        if blocks.isEmpty { blocks=[powers.isEmpty ? total/Double(max(1,n)) : powers.reduce(0,+)/Double(powers.count)] }
        func db(_ power:Double)->Double { -0.691+10*log10(max(1e-14,power)) }
        let absolute=blocks.filter{db($0) > -70}
        guard !absolute.isEmpty else { return -.infinity }
        let preliminary=db(absolute.reduce(0,+)/Double(absolute.count))
        let relative=absolute.filter{db($0)>preliminary-10}
        return db(relative.reduce(0,+)/Double(max(relative.count,1)))
    }
    static func apply(_ audio:inout [Float],rate:Int,target:Double,headroom:Double) {
        let loud=loudness(audio,rate:rate)
        guard loud.isFinite else { return }
        let target=max(-26,min(-14,target))
        let gain=Float(pow(10,max(-24,min(16,target-loud))/20))
        let limit=Float(pow(10,-max(1.0,headroom+0.3)/20))
        let window=max(1,rate/200)
        var maxima=[Float]()
        for a in stride(from:0,to:audio.count,by:window) {
            maxima.append(audio[a..<min(audio.count,a+window)].reduce(0){max($0,abs($1*gain))})
        }
        var envelope:Float=1
        let release=Float(exp(-1/(0.08*Double(rate))))
        for i in audio.indices {
            let block=i/window
            let cap=min(1,limit/max(1e-6,max(maxima[block],maxima[min(maxima.count-1,block+1)])))
            envelope=cap<envelope ? cap : release*envelope+(1-release)*cap
            audio[i] *= gain*envelope
        }
        var between=audio.reduce(0){max($0,abs($1))}
        if audio.count>3 {
            for i in 1..<(audio.count-2) {
                let b=audio[i],c=audio[i+1]
                if max(abs(b),abs(c)) < limit*0.68 { continue }
                let a=audio[i-1],d=audio[i+2]
                for t:Float in [0.25,0.5,0.75] {
                    let y=0.5*((2*b)+(-a+c)*t+(2*a-5*b+4*c-d)*t*t+(-a+3*b-3*c+d)*t*t*t)
                    between=max(between,abs(y))
                }
            }
        }
        if between>limit {
            let g=limit/between
            for i in audio.indices { audio[i] *= g }
        }
    }
}
