import Foundation

/// 唱片墙 and its 最近听过 shelf hang one record per album (REQ-1208, anson 12-08: the same cover
/// hung several times when several songs of one album were saved). The songs of an album go
/// behind that album's record; a song without an album is a record of its own.
struct AlbumStack: Equatable, Hashable {
    /// The album, or the song itself when it has none.
    let key: WorkID
    /// Newest first. The first one is the record in front; the stack sits where it is.
    var members: [WorkID]

    var front: WorkID { members[0] }
    var isGroup: Bool { members.count > 1 }
    /// What a hit target and its slip answer to. A record of one keeps that work's own id
    /// (`shop-work-<song>`), a stack answers to its album.
    var handle: WorkID { isGroup ? key : front }

    /// Groups `ids` (newest first) by `key`, keeping each group where its newest member was and
    /// the members' own order inside it. Repeated ids count once.
    static func group(_ ids: [WorkID], key: (WorkID) -> WorkID) -> [AlbumStack] {
        var stacks: [AlbumStack] = [], index: [WorkID: Int] = [:], seen = Set<WorkID>()
        for id in ids where seen.insert(id).inserted {
            let k = key(id)
            if let at = index[k] { stacks[at].members.append(id) }
            else { index[k] = stacks.count; stacks.append(AlbumStack(key: k, members: [id])) }
        }
        return stacks
    }

    /// An album is its own key; a song goes under the album it is on, when that album is in the
    /// catalogue; anything else stands alone.
    @MainActor static func key(for id: WorkID, in catalog: CatalogStore) -> WorkID {
        let canonical = catalog.canonicalID(for: id)
        guard let work = catalog.works[canonical] else { return canonical }
        if work.isAlbum { return canonical }
        if let raw = work.albumID {
            let album = catalog.canonicalID(for: raw)
            if album != canonical, catalog.works[album]?.isAlbum == true { return album }
        }
        return canonical
    }
}
