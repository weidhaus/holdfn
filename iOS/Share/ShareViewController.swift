import SwiftUI
import UIKit

/// HoldFn in the share sheet for audio and video files (§6.5), named in
/// Config/HoldFnShare-Info.plist. Stub until the import stage: the copy into
/// the App Group's Inbox/ (group.com.holdfn.HoldFn) and the sheet's words
/// come then.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: ShareSheet { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}

private struct ShareSheet: View {
    let done: () -> Void

    var body: some View {
        NavigationStack {
            Text("HoldFn")
                .navigationTitle("HoldFn")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done", action: done) }
        }
    }
}
