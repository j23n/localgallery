import GalleryModel

/// A made-up address book for the sample library.
public enum SampleContacts {
    public static let all = [
        lena,
        Contact(id: "contact:ada", name: "Ada Lindqvist"),
        Contact(id: "contact:lukas", name: "Lukas Brandt"),
        Contact(id: "contact:mira", name: "Mira Costa"),
        Contact(id: "contact:nora", name: "Nora Feld", nickname: "Lou"),
        Contact(id: "contact:tom", name: "Tom Okafor"),
    ]

    /// Linked to the Lena in the library.
    static let lena = Contact(id: "contact:lena", name: "Lena Berg")
}
