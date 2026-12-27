import GalleryModel
import Testing

@testable import LocalGallery

/// An editor in a window that shows all photos.
@MainActor private func openEditor(of id: EntityID = "photo:lake") async throws
    -> (LibraryModel, SectionChoice, EditorModel)
{
    let library = try await openSample()
    let editor = EditorModel(photo: try #require(library.index.photos[id]))
    let choice = SectionChoice(.photos)
    choice.editorOpened(editor)
    return (library, choice, editor)
}

/// The photo as the library has it now.
@MainActor private func photo(_ id: EntityID, in library: LibraryModel) async throws -> Photo {
    var updates = library.library.updates().makeAsyncIterator()
    let state = try #require(await updates.next())
    return try #require(state.photos.first { $0.id == id })
}

@MainActor @Test func anEditorWithoutChangesClosesWithoutAQuestion() async throws {
    let (_, choice, editor) = try await openEditor()
    choice.chosen = .people
    #expect(choice.section == .people)
    #expect(!choice.isAsking)

    choice.chosen = .photos
    // Changed and put back.
    let light = editor.steps.light
    editor.steps.light = .init(exposure: 0.5)
    #expect(choice.hasUnsavedEdit)
    editor.steps.light = light
    #expect(!choice.hasUnsavedEdit)
    choice.chosen = .people
    #expect(choice.section == .people)
}

@MainActor @Test func anotherSectionWaitsForTheAnswer() async throws {
    let (library, choice, editor) = try await openEditor()
    let versions = try await photo("photo:lake", in: library).edits
    editor.steps.light = .init(exposure: 0.5)
    choice.chosen = .people
    #expect(choice.isAsking)
    #expect(choice.section == .photos)
    // The sidebar stays there until then.
    #expect(choice.chosen == .photos)

    choice.isAsking = false
    choice.keepEditing()
    #expect(choice.chosen == .photos)
    #expect(editor.isChanged)

    choice.chosen = .people
    choice.discard()
    #expect(choice.section == .people)
    #expect(!editor.isChanged)
    #expect(try await photo("photo:lake", in: library).edits == versions)
}

@MainActor @Test func savingGoesOnToTheOtherSection() async throws {
    let (library, choice, editor) = try await openEditor()
    editor.steps.light = .init(exposure: 0.5)
    choice.chosen = .album("album:eibsee")
    #expect(await choice.save(to: library))
    #expect(choice.section == .album("album:eibsee"))
    #expect(!choice.hasUnsavedEdit)
    #expect(library.failure == nil)
    let lake = try await photo("photo:lake", in: library)
    #expect(lake.shown?.steps?.light?.exposure == 0.5)
}

@MainActor @Test func theEditorStaysWhenSavingFails() async throws {
    let (library, choice, editor) = try await openEditor()
    editor.steps.light = .init(exposure: 0.5)
    #expect(await library.perform(.erase(["photo:lake"])))
    choice.chosen = .people
    #expect(!(await choice.save(to: library)))
    #expect(choice.section == .photos)
    #expect(choice.chosen == .photos)
    #expect(choice.hasUnsavedEdit)
    #expect(library.failure != nil)
}

@MainActor @Test func nothingWaitsForAnEditorThatIsGone() async throws {
    let (_, choice, editor) = try await openEditor()
    editor.steps.light = .init(exposure: 0.5)
    choice.chosen = .people
    choice.editorClosed(editor)
    #expect(!choice.isAsking)
    #expect(choice.section == .people)
}

@MainActor @Test func quittingAsksOnlyForUnsavedChanges() async throws {
    let app = AppModel(source: .sample(.filled))
    let (_, _, editor) = try await openEditor()
    editor.steps.light = .init(exposure: 0.5)
    app.editorChanged(editor)
    app.editorChanged(editor)
    #expect(app.unsavedEditors.count == 1)
    editor.discard()
    #expect(app.unsavedEditors.isEmpty)
}

@MainActor @Test func theWindowClosesAfterTheAnswer() async throws {
    let (library, choice, editor) = try await openEditor()
    var closed = 0
    #expect(choice.canClose { closed += 1 })

    editor.steps.light = .init(exposure: 0.5)
    #expect(!choice.canClose { closed += 1 })
    #expect(choice.isAsking)
    choice.isAsking = false
    choice.keepEditing()
    #expect(!choice.canClose { closed += 1 })
    #expect(closed == 0)
    #expect(await choice.save(to: library))
    #expect(closed == 1)
}

@MainActor @Test func theWindowStaysWhenSavingFails() async throws {
    let (library, choice, editor) = try await openEditor()
    editor.steps.light = .init(exposure: 0.5)
    #expect(await library.perform(.erase(["photo:lake"])))
    var closed = 0
    #expect(!choice.canClose { closed += 1 })
    #expect(!(await choice.save(to: library)))
    #expect(closed == 0)
    #expect(choice.hasUnsavedEdit)
}
