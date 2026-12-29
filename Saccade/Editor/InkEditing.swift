import UIKit

/// The pages under a canvas, as shapes and the lasso need them: those of a notebook, or a drawing in a document.
@MainActor
protocol InkPages: AnyObject {
    var contents: [UUID: PageContent] { get }
    func isDark(_ page: UUID) -> Bool
    /// Changes what's on a page besides ink, as one step to undo.
    func edit(_ page: UUID, _ change: (inout PageContent) -> Void)
    /// Makes one step to undo of everything done in it, ink included.
    func grouped(_ body: () -> Void)
}

/// What the bars at the bottom do to whatever is selected on a canvas.
@MainActor
protocol InkEditing: AnyObject {
    var shapes: ShapeController! { get }
    /// Puts down what's selected.
    func endEditing()
    func deleteEditedItem()
    func changeFontSize(by step: CGFloat)
}
