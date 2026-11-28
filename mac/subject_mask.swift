// 프레임 폴더를 받아 반려동물 몸 윤곽 마스크(흑백 PNG)를 만든다. 맥 내장 Vision "피사체 분리" 기능.
// 맥 화면 영상에서 검은 코·눈이 배경과 같이 지워지지 않게, 몸 안쪽을 채우는 데 쓴다.
// 사용법: subject_mask <입력 폴더> <출력 폴더>
import Foundation
import Vision
import CoreImage
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 3 else { print("사용법: subject_mask <입력 폴더> <출력 폴더>"); exit(1) }
let inDir = URL(fileURLWithPath: args[1]), outDir = URL(fileURLWithPath: args[2])
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let files = try FileManager.default.contentsOfDirectory(at: inDir, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension.lowercased() == "png" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
let ctx = CIContext()
var misses = 0
for f in files {
    let out = outDir.appendingPathComponent(f.lastPathComponent)
    let handler = VNImageRequestHandler(url: f, options: [:])
    let req = VNGenerateForegroundInstanceMaskRequest()
    do {
        try handler.perform([req])
        guard let obs = req.results?.first else { misses += 1; continue }
        let mask = try obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler)
        let ci = CIImage(cvPixelBuffer: mask)
        guard let cg = ctx.createCGImage(ci, from: ci.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()),
              let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { misses += 1; continue }
        CGImageDestinationAddImage(dest, cg, nil)
        CGImageDestinationFinalize(dest)
    } catch { misses += 1 }
}
print("완료: \(files.count)장, 못 찾은 프레임 \(misses)장")
