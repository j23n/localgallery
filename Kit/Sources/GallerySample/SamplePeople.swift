import GalleryModel

/// Made-up people in the People app, for the sample library.
public enum SamplePeople {
    public static let all = [
        lena,
        PeopleEntry(id: "person:in-people-ada", name: "Ada", contactNames: ["Ada Lindqvist"]),
        PeopleEntry(id: "person:in-people-jonas", name: "Jonas Weber"),
        PeopleEntry(id: "person:in-people-lou", name: "Lou", contactNames: ["Nora Feld"]),
        PeopleEntry(id: "person:in-people-lucia", name: "Lucía Ortega"),
    ]

    /// Linked to the Lena in the library.
    static let lena = PeopleEntry(id: "person:in-people-lena", name: "Lena Berg", contactNames: ["Lena Berg"])
}
