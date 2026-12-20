// swift-tools-version: 6.1

import PackageDescription

let package = Package(
    name: "InternetData",
    // Swift concurrency ships in the OS from these releases rather than through
    // the back-deployment shim, and `Duration` (the honored `Retry-After`)
    // arrives in the same set.
    platforms: [
        .macOS(.v13), .iOS(.v16), .tvOS(.v16), .watchOS(.v9), .visionOS(.v1),
    ],
    products: [
        .library(name: "InternetData", targets: ["InternetData"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-openapi-generator", from: "1.13.1"),
        .package(url: "https://github.com/apple/swift-openapi-runtime", from: "1.12.1"),
        .package(url: "https://github.com/apple/swift-http-types", from: "1.4.0"),
        .package(url: "https://github.com/swift-server/swift-openapi-async-http-client", from: "1.5.0"),
        .package(url: "https://github.com/swift-server/async-http-client", from: "1.36.1"),
        // SHA-256 for the PKCE challenge, which Foundation lacks on Linux, already in
        // the graph via async-http-client. 4.5.1 fixes GHSA-8q93-f6xh-4f6f.
        .package(url: "https://github.com/apple/swift-crypto", "4.5.1"..<"5.0.0"),
        // Test only: local HTTP origins that prove the download redirect is never
        // followed, already in the graph via async-http-client. 2.106.0 fixes
        // GHSA-jxv2-8c92-h44j and GHSA-f9ww-2gg7-g965.
        .package(url: "https://github.com/apple/swift-nio", from: "2.106.0"),
    ],
    targets: [
        .target(
            name: "InternetData",
            dependencies: [
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
                .product(name: "OpenAPIAsyncHTTPClient", package: "swift-openapi-async-http-client"),
                .product(name: "AsyncHTTPClient", package: "async-http-client"),
                .product(name: "Crypto", package: "swift-crypto"),
            ],
            plugins: [
                .plugin(name: "OpenAPIGenerator", package: "swift-openapi-generator"),
            ],
        ),
        .testTarget(
            name: "InternetDataTests",
            dependencies: [
                "InternetData",
                .product(name: "AsyncHTTPClient", package: "async-http-client"),
                .product(name: "OpenAPIAsyncHTTPClient", package: "swift-openapi-async-http-client"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
            ],
        ),
    ],
)
