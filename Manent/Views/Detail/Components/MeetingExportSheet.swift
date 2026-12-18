import SwiftUI

/// Modal sheet for exporting meeting minutes in PDF, Markdown, and plain text
public struct MeetingExportSheet: View {
    public let onExportPDF: () throws -> Data
    public let onExportMarkdown: () -> String
    public let onExportEmailDraft: () -> EmailDraft
    public let onDismiss: () -> Void
    public var onShareFile: ((URL) -> Void)?
    
    @State private var exportFormat: ExportFormat = .pdf
    @State private var exportedText: String = ""
    @State private var exportedURL: URL?
    @State private var exportError: String?
    
    public init(
        onExportPDF: @escaping () throws -> Data,
        onExportMarkdown: @escaping () -> String,
        onExportEmailDraft: @escaping () -> EmailDraft,
        onDismiss: @escaping () -> Void,
        onShareFile: ((URL) -> Void)? = nil
    ) {
        self.onExportPDF = onExportPDF
        self.onExportMarkdown = onExportMarkdown
        self.onExportEmailDraft = onExportEmailDraft
        self.onDismiss = onDismiss
        self.onShareFile = onShareFile
    }
    
    public var body: some View {
        NavigationStack {
            Form {
                Section("Export Format") {
                    Picker("Format", selection: $exportFormat) {
                        Text("PDF Minutes").tag(ExportFormat.pdf)
                        Text("Markdown Document").tag(ExportFormat.markdownText)
                        Text("Plain Text").tag(ExportFormat.plainText)
                    }
                    .pickerStyle(.segmented)
                }
                
                Section("Actions") {
                    if exportFormat == .pdf {
                        Button {
                            do {
                                let data = try onExportPDF()
                                guard data.starts(with: Data("%PDF-".utf8)) else {
                                    throw ExportError.pdfGenerationFailed("The generated file is not a PDF document.")
                                }
                                let url = FileManager.default.temporaryDirectory.appendingPathComponent("Manent-\(UUID().uuidString).pdf")
                                try data.write(to: url, options: .atomic)
                                exportedURL = url
                            } catch { exportError = error.localizedDescription }
                        } label: { Label("Generate & Share PDF", systemImage: "doc.richtext") }
                        if let exportedURL {
                            if let onShareFile {
                                Button { onShareFile(exportedURL) } label: { Label("Share PDF", systemImage: "square.and.arrow.up") }
                            } else {
                                ShareLink(item: exportedURL) { Label("Share PDF", systemImage: "square.and.arrow.up") }
                            }
                        }
                    } else {
                        Button {
                            let text = exportFormat == .plainText ? onExportEmailDraft().body : onExportMarkdown()
                            UIPasteboard.general.string = text
                        } label: { Label(exportFormat == .plainText ? "Copy Plain Text" : "Copy Markdown", systemImage: "doc.on.doc") }
                    }
                    
                    Button {
                        let draft = onExportEmailDraft()
                        UIPasteboard.general.string = "\(draft.subject)\n\n\(draft.body)"
                    } label: { Label("Copy Email Draft", systemImage: "envelope") }
                }
            }
            .navigationTitle("Export Minutes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done", action: onDismiss) }
            }
        }
        .presentationDetents([.medium])
        .recordErrorAlert("Export failed", message: $exportError)
    }
}
