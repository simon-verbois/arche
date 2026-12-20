import Flutter
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, UIDocumentPickerDelegate {
  private var folderResult: FlutterResult?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ArcheFolderImport") else {
      return
    }
    let channel = FlutterMethodChannel(name: "eu.arche/files", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "pickImportDirectory" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let self, self.folderResult == nil,
        let controller = UIApplication.shared.connectedScenes
          .compactMap({ $0 as? UIWindowScene })
          .filter({ $0.activationState == .foregroundActive })
          .compactMap({ $0.keyWindow?.rootViewController }).first
      else {
        result(FlutterError(code: "folderImport", message: nil, details: nil))
        return
      }
      self.folderResult = result
      let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
      picker.delegate = self
      controller.present(picker, animated: true)
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    folderResult?(nil)
    folderResult = nil
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let result = folderResult else { return }
    guard let source = urls.first else {
      documentPickerWasCancelled(controller)
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      let files = FileManager.default
      let staging = files.temporaryDirectory.appendingPathComponent("folder-import-\(UUID())")
      let destination = staging.appendingPathComponent(source.lastPathComponent)
      let accessing = source.startAccessingSecurityScopedResource()
      defer { if accessing { source.stopAccessingSecurityScopedResource() } }
      let response: Any
      do {
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { url in
          do {
            try files.copyItem(at: url, to: destination)
          } catch {
            copyError = error
          }
        }
        if let error = copyError ?? coordinationError { throw error }
        response = destination.path
      } catch {
        try? files.removeItem(at: staging)
        response = FlutterError(code: "folderImport", message: error.localizedDescription, details: nil)
      }
      DispatchQueue.main.async {
        self.folderResult = nil
        result(response)
      }
    }
  }
}
