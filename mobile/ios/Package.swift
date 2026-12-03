// swift-tools-version: 5.9
// SPDX-License-Identifier: AGPL-3.0-or-later

import PackageDescription

let package = Package(
    name: "OPSLaunchCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v13),
    ],
    products: [
        .library(name: "OPSLaunchCore", targets: ["OPSLaunchCore"]),
        .library(name: "OPSLaunchRangeRenderSupport", targets: ["OPSLaunchRangeRenderSupport"]),
    ],
    targets: [
        .target(name: "OPSLaunchCore"),
        .target(
            name: "OPSLaunchOpenEXRCore",
            path: "Sources/OPSLaunchOpenEXRCore",
            exclude: [
                "licenses",
                "external/deflate/lib",
                "external/OpenJPH/core/codestream/ojph_codestream_avx.cpp",
                "external/OpenJPH/core/codestream/ojph_codestream_avx2.cpp",
                "external/OpenJPH/core/codestream/ojph_codestream_sse.cpp",
                "external/OpenJPH/core/codestream/ojph_codestream_sse2.cpp",
                "external/OpenJPH/core/codestream/ojph_codestream_vsx.cpp",
                "external/OpenJPH/core/codestream/ojph_codestream_wasm.cpp",
                "external/OpenJPH/core/coding/ojph_block_decoder_avx2.cpp",
                "external/OpenJPH/core/coding/ojph_block_decoder_vsx.cpp",
                "external/OpenJPH/core/coding/ojph_block_decoder_wasm.cpp",
                "external/OpenJPH/core/coding/ojph_block_encoder_avx2.cpp",
                "external/OpenJPH/core/coding/ojph_block_encoder_avx512.cpp",
                "external/OpenJPH/core/transform/ojph_colour_avx.cpp",
                "external/OpenJPH/core/transform/ojph_colour_avx2.cpp",
                "external/OpenJPH/core/transform/ojph_colour_sse.cpp",
                "external/OpenJPH/core/transform/ojph_colour_sse2.cpp",
                "external/OpenJPH/core/transform/ojph_colour_vsx.cpp",
                "external/OpenJPH/core/transform/ojph_colour_wasm.cpp",
                "external/OpenJPH/core/transform/ojph_transform_avx.cpp",
                "external/OpenJPH/core/transform/ojph_transform_avx2.cpp",
                "external/OpenJPH/core/transform/ojph_transform_avx512.cpp",
                "external/OpenJPH/core/transform/ojph_transform_sse.cpp",
                "external/OpenJPH/core/transform/ojph_transform_sse2.cpp",
                "external/OpenJPH/core/transform/ojph_transform_vsx.cpp",
                "external/OpenJPH/core/transform/ojph_transform_wasm.cpp"
            ],
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("."),
                .headerSearchPath("external/zstd/lib"),
                .headerSearchPath("external/deflate/lib"),
                .headerSearchPath("external/deflate"),
                .headerSearchPath("external/OpenJPH/core"),
                .headerSearchPath("external/OpenJPH/core/openjph"),
                .headerSearchPath("external/OpenJPH/core/shared"),
                .headerSearchPath("Imath"),
                .define("OPENEXRCORE_EXPORTS"),
                .define("OPENEXR_USE_INTERNAL_DEFLATE", to: "1"),
                .define("OPENEXR_USE_INTERNAL_ZSTD", to: "1"),
                .define("OJPH_DISABLE_SIMD", to: "1")
            ],
            cxxSettings: [
                .headerSearchPath("."),
                .headerSearchPath("external/OpenJPH/core"),
                .headerSearchPath("external/OpenJPH/core/openjph"),
                .headerSearchPath("external/OpenJPH/core/shared"),
                .headerSearchPath("Imath"),
                .define("OPENEXRCORE_EXPORTS"),
                .define("OJPH_DISABLE_SIMD", to: "1")
            ],
            linkerSettings: [.linkedLibrary("c++")]
        ),
        .target(name: "OPSLaunchRangeRenderSupport", dependencies: ["OPSLaunchCore", "OPSLaunchOpenEXRCore"], resources: [.process("Resources")]),
        .testTarget(name: "OPSLaunchCoreTests", dependencies: ["OPSLaunchCore"]),
        .testTarget(name: "OPSLaunchRangeRenderSupportTests", dependencies: ["OPSLaunchRangeRenderSupport"], resources: [.copy("SourceImageGradeFixtures"), .copy("SourceNormalMapFixtures"), .copy("SourceFourImageFixtures"), .copy("MulchLinearFixtures"), .copy("LiveFloorFixtures"), .copy("BunkerFrameFixtures"), .copy("RampWeightFixtures"), .copy("SourceFloorFixtures")]),
    ],
    cxxLanguageStandard: .cxx17
)
