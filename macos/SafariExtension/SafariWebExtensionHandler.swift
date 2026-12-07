import Foundation

// The extension talks to BikeControl over loopback WebSockets from its own
// scripts (see browser_extension/), so native messaging has nothing to do.
// Safari still needs a principal class for the extension point.
class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
  func beginRequest(with context: NSExtensionContext) {
    context.completeRequest(returningItems: [], completionHandler: nil)
  }
}
