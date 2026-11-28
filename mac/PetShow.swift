// 반려동물이 맥 화면 위에 나타나는 앱. 테두리 없는 투명 창에 배경이 투명한 영상을 띄운다.
// 마우스 클릭은 아래 창으로 그대로 통과한다. 다 보여 주면 스스로 종료.
//
// 만들기: swiftc -O PetShow.swift -o PetShow
// 실행:
//   걷기:   ./PetShow walk_alpha.mov [화면 위에서부터 높이 비율 0~1] [초당 픽셀]
//           → 화면 왼쪽에서 오른쪽으로 가로질러 걸어간다
//   반기기: ./PetShow greet_alpha.mov greet [보여 줄 초]
//           → 화면 위쪽 가운데(장치 쪽)에서 작게 튀어나와 화면 가운데에 크게 커지고,
//             반가워하다가 스르르 사라진다

import AppKit
import AVFoundation
import QuartzCore

let args = CommandLine.arguments
let videoPath = args.count > 1 ? args[1] : "walk_alpha.mov"
let greetMode = args.count > 2 && args[2] == "greet"

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

guard let screen = NSScreen.main else { exit(1) }
let asset = AVURLAsset(url: URL(fileURLWithPath: videoPath))
let natural = asset.tracks(withMediaType: .video).first?.naturalSize ?? CGSize(width: 600, height: 338)
let frame = screen.frame

// 반기기는 화면 높이의 70%까지 크게, 걷기는 영상 크기 그대로
let scale: CGFloat = greetMode ? min(frame.height * 0.7 / natural.height, frame.width * 0.8 / natural.width) : 1
let size = NSSize(width: natural.width * scale, height: natural.height * scale)

let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                      styleMask: .borderless, backing: .buffered, defer: false)
window.isOpaque = false
window.backgroundColor = .clear
window.hasShadow = false
window.level = .floating
window.ignoresMouseEvents = true
window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]

let view = NSView(frame: NSRect(origin: .zero, size: size))
view.wantsLayer = true
view.layer?.backgroundColor = NSColor.clear.cgColor
window.contentView = view

let item = AVPlayerItem(url: URL(fileURLWithPath: videoPath))
let player = AVQueuePlayer()
let looper = AVPlayerLooper(player: player, templateItem: item)
player.isMuted = true
let layer = AVPlayerLayer(player: player)
layer.frame = view.bounds
layer.videoGravity = .resizeAspect
layer.backgroundColor = NSColor.clear.cgColor
layer.pixelBufferAttributes = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
view.layer?.addSublayer(layer)

if greetMode {
    // 장치는 맥 화면 위쪽 가운데에 있다고 보고, 거기서 튀어나오는 것처럼 작게 시작해서 커진다
    let seconds = args.count > 3 ? Double(args[3]) ?? 8 : 8
    let center = CGPoint(x: frame.midX, y: frame.minY + frame.height * 0.45)
    let finalOrigin = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
    window.setFrame(NSRect(origin: finalOrigin, size: size), display: false)
    // 창은 처음부터 최종 크기, 안의 그림만 작게 → 크게 (창 크기를 바꾸면 영상이 덜컥거린다)
    // 장치(화면 위쪽 가운데)에서 튀어나오는 느낌: 작게, 위쪽에서 시작
    let start = CATransform3DConcat(CATransform3DMakeScale(0.25, 0.25, 1),
                                    CATransform3DMakeTranslation(0, size.height * 0.55, 0))
    layer.transform = start
    layer.opacity = 0
    window.orderFrontRegardless()
    player.play()

    CATransaction.begin()
    CATransaction.setAnimationDuration(0.25)  // 펑 하고 튀어나오게 빠르게
    CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.15, 1.6, 0.35, 1)) // 크게 튕기듯
    layer.transform = CATransform3DIdentity
    layer.opacity = 1
    CATransaction.commit()

    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.6)
        CATransaction.setCompletionBlock {
            _ = looper
            NSApp.terminate(nil)
        }
        layer.opacity = 0
        CATransaction.commit()
    }
} else {
    let heightRatio = args.count > 2 ? Double(args[2]) ?? 0.55 : 0.55
    var x = frame.minX - size.width
    let y = frame.maxY - frame.height * heightRatio - size.height / 2
    window.setFrameOrigin(NSPoint(x: x, y: y))
    window.orderFrontRegardless()
    player.play()
    // 걷는 속도 (영상 속 다리 움직임에 맞춘 값)
    let speed: CGFloat = args.count > 3 ? CGFloat(Double(args[3]) ?? 150) : 150
    let tick: TimeInterval = 1.0 / 60.0
    Timer.scheduledTimer(withTimeInterval: tick, repeats: true) { t in
        x += speed * CGFloat(tick)
        window.setFrameOrigin(NSPoint(x: x, y: y))
        if x > frame.maxX {
            t.invalidate()
            _ = looper
            NSApp.terminate(nil)
        }
    }
}

app.run()
