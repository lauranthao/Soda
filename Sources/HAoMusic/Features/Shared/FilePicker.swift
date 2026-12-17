import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

/// One document picker for the whole app.
///
/// On iOS the system SwiftUI file importer leaves some script files
/// unselectable, and two of them on the same screen interfere with each
/// other, so every file or folder pick goes through this class instead:
/// it presents the system document picker directly from the topmost view
/// controller. On macOS the same request is served by the SwiftUI file
/// importer hosted by ``FilePickerHost``.
///
/// A cancelled pick is silent: the completion is never called. A pick that
/// cannot even be presented reports a failure instead.
@MainActor
final class FilePicker: ObservableObject {
    @Published var isPresented = false
    @Published var contentTypes: [UTType] = [.item]
    @Published var allowsMultipleSelection = false

    private var completion: ((Result<[URL], Error>) -> Void)?
    #if os(iOS)
    private var delegate: FilePickerDelegate?
    #endif

    /// Asks the user to pick files or folders.
    ///
    /// - Parameters:
    ///   - contentTypes: what can be picked; `.item` accepts any file.
    ///   - asCopy: when true the picked files are imported into the app
    ///     before the completion runs, so they stay readable afterwards.
    ///     Pass false for large files that are read in place instead.
    ///   - allowsMultipleSelection: whether more than one item can be picked.
    ///   - completion: called with the picked URLs, or with an error when
    ///     the picker itself failed. Never called when the user cancels,
    ///     or when another pick is already in progress.
    func present(
        contentTypes: [UTType],
        asCopy: Bool = true,
        allowsMultipleSelection: Bool = false,
        completion: @escaping (Result<[URL], Error>) -> Void
    ) {
        guard self.completion == nil else { return }
        self.completion = completion
        self.contentTypes = contentTypes
        self.allowsMultipleSelection = allowsMultipleSelection
        #if os(iOS)
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: asCopy)
        picker.allowsMultipleSelection = allowsMultipleSelection
        let delegate = FilePickerDelegate(owner: self)
        picker.delegate = delegate
        self.delegate = delegate
        guard let presenter = Self.topViewController() else {
            finish(with: .failure(CocoaError(.fileReadUnknown)))
            return
        }
        presenter.present(picker, animated: true)
        #elseif os(macOS)
        isPresented = true
        #endif
    }

    /// The SwiftUI file importer (macOS host) reports back through here.
    /// A user-cancelled pick clears the request without calling the
    /// completion, matching the iOS behaviour.
    func handleFileImporterResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            finish(with: .success(urls))
        case .failure(let error):
            if (error as? CocoaError)?.code == .userCancelled {
                clearRequest()
            } else {
                finish(with: .failure(error))
            }
        }
    }

    /// A pick finished: wait for the picker to dismiss before reporting,
    /// so a caller showing an alert does not have it swallowed by the
    /// still-dismissing picker.
    fileprivate func finishPicking(urls: [URL]) {
        #if os(iOS)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.finish(with: .success(urls))
        }
        #else
        finish(with: .success(urls))
        #endif
    }

    /// A cancelled pick: drop the request without calling the completion.
    fileprivate func cancelPicking() {
        clearRequest()
    }

    private func finish(with result: Result<[URL], Error>) {
        guard let completion else { return }
        clearRequest()
        completion(result)
    }

    private func clearRequest() {
        completion = nil
        isPresented = false
        #if os(iOS)
        delegate = nil
        #endif
    }

    #if os(iOS)
    /// The foreground scene's key window, walked to the topmost presented
    /// view controller — the only place a picker can be presented from.
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.first(where: { $0.activationState == .foregroundActive })?
            .windows.first(where: \.isKeyWindow),
            var top = window.rootViewController else { return nil }
        while let presented = top.presentedViewController { top = presented }
        return top
    }
    #endif
}


#if os(iOS)
/// The document picker delegate, kept at file level so it is not nested
/// inside the picker class it reports to.
@MainActor
private final class FilePickerDelegate: NSObject, UIDocumentPickerDelegate {
    private weak var owner: FilePicker?

    init(owner: FilePicker) {
        self.owner = owner
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        owner?.finishPicking(urls: urls)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        owner?.cancelPicking()
    }
}
#endif

/// Hosts the macOS file importer for a `FilePicker`. On iOS this is a
/// pass-through: the picker is presented imperatively and needs no host.
/// Attach it to a stable ancestor — a page root, never a section that
/// re-renders — so a re-render cannot dismiss the picker.
struct FilePickerHost: ViewModifier {
    @ObservedObject var picker: FilePicker

    func body(content: Content) -> some View {
        #if os(macOS)
        content.fileImporter(
            isPresented: $picker.isPresented,
            allowedContentTypes: picker.contentTypes,
            allowsMultipleSelection: picker.allowsMultipleSelection
        ) { result in
            picker.handleFileImporterResult(result)
        }
        #else
        content
        #endif
    }
}

extension View {
    func filePickerHost(_ picker: FilePicker) -> some View {
        modifier(FilePickerHost(picker: picker))
    }
}
