// swift-tools-version: 5.9
import PackageDescription

// Официальные iOS-сборки sherpa-onnx 2.0.4. Свой манифест нужен потому, что Xcode 27.3 не распаковывает
// macOS-архивы официального пакета (битая ссылка Resources), а без них пакет не собирается.
let package = Package(
    name: "SherpaOnnx",
    platforms: [.iOS(.v15)],
    products: [.library(name: "SherpaOnnx", targets: ["SherpaOnnx"]), .library(name: "CTinyASR", targets: ["CTinyASR"])],
    targets: [
        .binaryTarget(
            name: "SherpaOnnxIOS",
            url: "https://github.com/k2-fsa/sherpa-onnx/releases/download/xcframework/sherpa-onnx-v2.0.4-ios-static.xcframework.zip",
            checksum: "4a4e58ea56acfb240003cb2fcf15c88117b3afbc75e779ab7fa12c7a005c8979"),
        // Для iPhone своя сборка onnxruntime 1.28.2 с KleidiAI: без него модель на 4 бита вдвое медленнее (см. README).
        // Для симулятора взята готовая из csukuangfj/onnxruntime-libs.
        .binaryTarget(
            name: "OnnxruntimeIOS",
            url: "https://github.com/iamrlufe/hatshy/releases/download/onnxruntime-1.28.2/onnxruntime-1.28.2-kleidiai.xcframework.zip",
            checksum: "67de5578267dc038fb6f3739175402e6d7d06de8c0fae768e4afec8c114d661e"),
        .target(
            name: "SherpaOnnx",
            dependencies: ["SherpaOnnxIOS", "OnnxruntimeIOS"],
            path: "Sources",
            linkerSettings: [.linkedLibrary("c++")]),
        // Движок лёгкой модели, собран из исходников (см. tinyasr-build.json).
        .binaryTarget(name: "TinyASRLib", path: "tinyasr.xcframework"),
        .target(name: "CTinyASR", dependencies: ["TinyASRLib"], path: "CTinyASR"),
    ]
)
