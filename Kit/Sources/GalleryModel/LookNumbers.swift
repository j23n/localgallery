/// What there is about faces in the library, in numbers. Photos in Recently
/// Deleted don't count.
public struct FaceNumbers: Hashable, Sendable {
    public var faces = 0
    public var unnamed = 0
    public var people = 0

    public init(faces: Int = 0, unnamed: Int = 0, people: Int = 0) {
        self.faces = faces
        self.unnamed = unnamed
        self.people = people
    }
}

/// The same about tags.
public struct TagNumbers: Hashable, Sendable {
    /// The photos with a tag.
    public var photos = 0
    /// How many different tags there are.
    public var tags = 0
    /// Those of them that the person gave a photo, not the app.
    public var own = 0

    public init(photos: Int = 0, tags: Int = 0, own: Int = 0) {
        self.photos = photos
        self.tags = tags
        self.own = own
    }
}

extension LibraryState {
    public var faceNumbers: FaceNumbers {
        var result = FaceNumbers(people: people.count)
        for photo in photos where photo.trashed == nil {
            result.faces += photo.faces.count
            result.unnamed += photo.faces.count { $0.person == nil }
        }
        return result
    }

    public var tagNumbers: TagNumbers {
        var result = TagNumbers()
        var all: Set<String> = []
        var own: Set<String> = []
        for photo in photos where photo.trashed == nil && !photo.tags.isEmpty {
            result.photos += 1
            all.formUnion(photo.tags)
            own.formUnion(photo.tags.lazy.filter { !photo.foundTags.contains($0) })
        }
        result.tags = all.count
        result.own = own.count
        return result
    }
}
