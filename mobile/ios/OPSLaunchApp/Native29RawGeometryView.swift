// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Combine
import Foundation
import RealityKit
import simd
import SwiftUI
import OPSLaunchRangeRenderSupport

/// Raw import evidence only. No renderer, catalog admission, or material edits.
struct Native29RawGeometryView: View {
    @StateObject private var model = Native29RawGeometryModel()
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("GN234 raw geometry readback").font(.title2)
            Text("DEBUG diagnostic · original source context · no scene admission")
            Text(model.message).font(.caption).textSelection(.enabled)
            Text("This records imported attributes, not a rendered image or GPU completion.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .onAppear { model.start() }
        .onDisappear { model.cancel() }
    }
}

@MainActor
private final class Native29RawGeometryModel: ObservableObject {
    @Published var message = "Preparing exact source verification…"
    private var session = Native29SourceBaselineSession()
    private var work: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var operationDeadline = Native29RawGeometryDeadline()
    private var directory: URL?
    private var completed: [String] = []
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        let generation = session.begin(ownerID: "gn234-raw-import", cameraID: "none")
        work = Task { [weak self] in
            guard let self else { return }
            do {
                let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                             appropriateFor: nil, create: true)
                let root = documents.appendingPathComponent(Native29RawGeometry.namespace, isDirectory: true)
                    .appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
                guard !FileManager.default.fileExists(atPath: root.path) else { throw ReadbackError.outputCollision }
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                directory = root
                arm(seconds: 180, generation: generation)
                try progress("sourceContextLoading")
                guard #available(iOS 26.0, *) else { throw ReadbackError.unsupportedOS }
                let assetLocation: Native29DiagnosticAssetLocation
                do {
                    assetLocation = try resolveNative29DiagnosticAssetLocation()
                } catch {
                    throw ReadbackError.missingAssets
                }
                let package = assetLocation.packageRoot
                try await verifySource(package: package)
                try check(generation)
                try progress("sourceContextVerified")
                let rawGeometryRoot = assetLocation.rawGeometryRoot
                let contextData = try Data(contentsOf: rawGeometryRoot.appendingPathComponent(Native29RawGeometry.contextFile))
                let context = try Native29RawGeometry.load(contextData)
                try contextData.write(to: root.appendingPathComponent(Native29RawGeometry.contextFile), options: .atomic)
                for pin in context.models + [context.canonical] {
                    try check(generation)
                    arm(seconds: 120, generation: generation)
                    let inputRoot = pin.id == "canonical" ? package : rawGeometryRoot
                    try progress("authenticating:\(pin.id)")
                    try pin.validate(Data(contentsOf: inputRoot.appendingPathComponent(pin.member)))
                    try check(generation)
                    try progress("importing:\(pin.id)")
                    // Function scope releases each app-owned entity/readback
                    // before the next model. Importer-internal caches are unobserved.
                    try await importAndRead(pin: pin, url: inputRoot.appendingPathComponent(pin.member),
                                            output: root.appendingPathComponent(pin.id), generation: generation)
                    try check(generation)
                    completed.append(pin.id)
                    try progress("readbackSaved:\(pin.id)")
                }
                try check(generation)
                try progress("completed")
                session.finish(generation: generation)
                operationDeadline.clear()
                timer?.cancel(); timer = nil
            } catch {
                guard session.accepts(generation: generation) else { return }
                session.fail(generation: generation, message: String(describing: error))
                operationDeadline.clear()
                timer?.cancel(); timer = nil
                try? progress("failed", error: String(describing: error))
            }
        }
    }

    func cancel() {
        guard case .loading = session.state else { return }
        session.cancel()
        operationDeadline.clear()
        work?.cancel(); work = nil
        timer?.cancel(); timer = nil
        try? progress("cancelled")
    }

    private func arm(seconds: Double, generation: UInt64) {
        timer?.cancel()
        let ticket = operationDeadline.arm(until: Date().addingTimeInterval(seconds))
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard !Task.isCancelled, let self, operationDeadline.accepts(ticket),
                  session.accepts(generation: generation) else { return }
            session.fail(generation: generation, message: "Operation deadline exceeded")
            operationDeadline.clear()
            work?.cancel()
            try? progress("failed", error: "Operation deadline exceeded; late importer completion is ignored.")
        }
    }

    private func check(_ generation: UInt64) throws {
        try Native29RawGeometry.check(session: session, generation: generation,
                                      deadline: operationDeadline.current?.date ?? .distantPast)
    }

    private func progress(_ stage: String, error: String? = nil) throws {
        message = error.map { "\(stage): \($0)" } ?? stage
        print("Native29RawGeometry \(message)")
        guard let directory else { return }
        let data: [String: Any] = ["schema": "Native29.RawGeometryStatus.v1", "stage": stage,
            "generation": session.generation, "completedModels": completed, "failure": error ?? "",
            "contextSHA256": Native29RawGeometry.contextSHA256,
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
            "appBuild": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
            "date": ISO8601DateFormatter().string(from: Date()), "productionAdmission": false,
            "observation": "CPU-visible native imported attributes only; no renderer/GPU/display acknowledgment or allocation claim"]
        try JSONSerialization.data(withJSONObject: data, options: [.prettyPrinted, .sortedKeys])
            .write(to: directory.appendingPathComponent("status.json"), options: .atomic)
    }

    private func verifySource(package: URL) async throws {
        let context = try await Native29DiagnosticContext.loadOffMain(rootPath: package.path).get()
        let baseline = try Native29SourceBaselineContract.loadBundled()
        guard baseline.validate(manifest: context.source.visualManifest).isEmpty,
              baseline.validateDiagnosticContract(byteCount: context.diagnosticContractByteCount,
                                                   sha256: context.diagnosticContractSHA256) == nil else {
            throw ReadbackError.sourceContext
        }
    }

    @available(iOS 26.0, *)
    private func importAndRead(pin: Native29RawGeometry.Model, url: URL, output: URL,
                               generation: UInt64) async throws {
        let entity = try await Entity(contentsOf: url)
        try check(generation)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        var rows: [[String: Any]] = []
        var serial = 0
        var binaryBytes = 0
        func matrix(_ value: simd_float4x4) -> [Float] {
            (0..<4).flatMap { c in (0..<4).map { r in value[c][r] } }
        }
        func write<T>(_ array: [T], label: String) throws -> [String: Any] {
            try check(generation)
            let bytes = array.withUnsafeBytes { Data($0) }
            let member = "buffer-\(serial).bin"; serial += 1; binaryBytes += bytes.count
            try bytes.write(to: output.appendingPathComponent(member), options: .atomic)
            return ["member": member, "bytes": bytes.count, "sha256": Native29RawGeometry.digest(bytes),
                    "scalarCount": array.count, "scalarStride": MemoryLayout<T>.stride,
                    "encoding": label, "byteOrder": "little"]
        }
        func walk(_ current: Entity, path: String) async throws {
            try check(generation)
            var row: [String: Any] = ["path": path, "name": current.name,
                "localTransformColumnMajor": matrix(current.transform.matrix),
                "worldTransformColumnMajor": matrix(current.transformMatrix(relativeTo: nil))]
            if let model = current.components[ModelComponent.self] {
                row["materials"] = model.materials.enumerated().map { index, value in
                    ["index": index, "name": value.name ?? "unnamed", "type": String(describing: type(of: value))] as [String: Any]
                }
                row["instances"] = model.mesh.contents.instances.map {
                    ["id": $0.id, "model": $0.model, "transformColumnMajor": matrix($0.transform)] as [String: Any]
                }
                var meshes: [[String: Any]] = []
                for mesh in model.mesh.contents.models {
                    var parts: [[String: Any]] = []
                    for part in mesh.parts {
                        var buffers: [[String: Any]] = []
                        for (id, buffer) in part.buffers.sorted(by: { $0.key.name < $1.key.name }) {
                            await Task.yield()
                            try check(generation)
                            let entry: [String: Any] = try autoreleasepool {
                                var item: [String: Any] = ["name": id.name, "isCustom": id.isCustom,
                                    "count": buffer.count, "rate": String(describing: buffer.rate),
                                    "elementType": String(describing: buffer.elementType)]
                                switch buffer.elementType {
                                case .simd2Float:
                                    if let a = buffer.get(SIMD2<Float>.self)?.elements { item["data"] = try write(a.flatMap { [$0.x, $0.y] }, label: "float32x2") }
                                case .simd3Float:
                                    if let a = buffer.get(SIMD3<Float>.self)?.elements { item["data"] = try write(a.flatMap { [$0.x, $0.y, $0.z] }, label: "float32x3") }
                                case .simd4Float:
                                    if let a = buffer.get(SIMD4<Float>.self)?.elements { item["data"] = try write(a.flatMap { [$0.x, $0.y, $0.z, $0.w] }, label: "float32x4") }
                                case .uInt32:
                                    if let a = buffer.get(UInt32.self)?.elements { item["data"] = try write(a, label: "uint32") }
                                case .uInt16:
                                    if let a = buffer.get(UInt16.self)?.elements { item["data"] = try write(a, label: "uint16") }
                                case .uInt8:
                                    if let a = buffer.get(UInt8.self)?.elements { item["data"] = try write(a, label: "uint8") }
                                case .int32:
                                    if let a = buffer.get(Int32.self)?.elements { item["data"] = try write(a, label: "int32") }
                                case .float:
                                    if let a = buffer.get(Float.self)?.elements { item["data"] = try write(a, label: "float32") }
                                default: break
                                }
                                if item["data"] == nil { item["readback"] = "unsupported or unavailable; not reconstructed" }
                                return item
                            }
                            buffers.append(entry)
                        }
                        parts.append(["id": part.id, "materialIndex": part.materialIndex, "buffers": buffers])
                    }
                    meshes.append(["id": mesh.id, "parts": parts])
                }
                row["meshes"] = meshes
            }
            rows.append(row)
            for (index, child) in current.children.enumerated() {
                try await walk(child, path: path + "/\(index):\(child.name)")
            }
        }
        try await walk(entity, path: "0:\(entity.name)")
        try check(generation)
        let report: [String: Any] = ["schema": "Native29.RealityKitGeometryReadback.v1",
            "sourceSHA256": pin.sha256, "sourceBytes": pin.bytes, "entities": rows,
            "contextSHA256": Native29RawGeometry.contextSHA256, "binaryBytes": binaryBytes,
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "source": "Public RealityKit Entity, MeshResource.contents and AnyMeshBuffer.get APIs; no attribute writes",
            "comparisonStatus": "pending external authenticated source reconciliation", "productionAdmission": false]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("report.json"), options: .atomic)
    }
    private enum ReadbackError: Error { case unsupportedOS, missingAssets, sourceContext, outputCollision }
}
#endif
