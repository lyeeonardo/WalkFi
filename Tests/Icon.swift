import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

@main struct Icon {
    static func main() {
        let dir = URL(fileURLWithPath: CommandLine.arguments[1])
        let space = CGColorSpaceCreateDeviceRGB()
        let types = ["icp4","ic11","icp5","ic12","ic07","ic13","ic08","ic14","ic09","ic10"]
        var chunks = Data(), index = 0
        func part(_ key:String,_ png:Data) -> Data {
            var n = UInt32(png.count + 8).bigEndian
            return Data(key.utf8) + withUnsafeBytes(of:&n){Data($0)} + png
        }
        for size in [16,32,128,256,512] {
            for scale in 1...2 {
                let w = size*scale
                let file = dir.appendingPathComponent("icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png")
                let ctx = CGContext(data:nil,width:w,height:w,bitsPerComponent:8,bytesPerRow:w*4,space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.scaleBy(x:CGFloat(w)/1024,y:CGFloat(w)/1024)
                ctx.addPath(CGPath(roundedRect:CGRect(x:90,y:90,width:844,height:844),cornerWidth:199,cornerHeight:199,transform:nil));ctx.clip()
                let gradient = CGGradient(colorsSpace:space,colors:[CGColor(red:0.05,green:0.79,blue:0.64,alpha:1),CGColor(red:0.02,green:0.48,blue:0.85,alpha:1),CGColor(red:0.16,green:0.23,blue:0.71,alpha:1)] as CFArray,locations:[0,0.54,1])!
                ctx.drawLinearGradient(gradient,start:CGPoint(x:80,y:930),end:CGPoint(x:895,y:85),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
                ctx.setStrokeColor(CGColor(gray:1,alpha:1));ctx.setLineCap(.round);ctx.setLineJoin(.round)
                ctx.setLineWidth(65)
                for radius in [408,285,162] {
                    ctx.addArc(center:CGPoint(x:512,y:355),radius:CGFloat(radius),startAngle:0.255 * .pi,endAngle:0.745 * .pi,clockwise:false)
                    ctx.strokePath()
                }
                ctx.setLineWidth(46)
                ctx.addLines(between:[CGPoint(x:245,y:320),CGPoint(x:408,y:320),CGPoint(x:480,y:415),CGPoint(x:553,y:233),CGPoint(x:615,y:320),CGPoint(x:779,y:320)])
                ctx.strokePath()
                let dest = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString,1,nil)!
                CGImageDestinationAddImage(dest,ctx.makeImage()!,nil)
                precondition(CGImageDestinationFinalize(dest))
                chunks.append(part(types[index],try! Data(contentsOf:file)))
                index += 1
            }
        }
        try! part("icns",chunks).write(to:URL(fileURLWithPath:CommandLine.arguments[2]))
    }
}
