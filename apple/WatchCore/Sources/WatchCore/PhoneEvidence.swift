import Foundation

/// Temporary results only. Quotes are checked against their UTF-8 hash and
/// Unicode scalar interval before display. They are never added to the outbox.
public struct EvidenceExcerpt: Decodable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let kind: String
    public let sourceVersionID: String
    public let readAt: String
    public let quote: String
    public let start: Int
    public let end: Int
    public let sha256: String
    public let chunkSHA256: String
    enum CodingKeys: String, CodingKey {
        case id, title, kind, quote, start, end, sha256
        case sourceVersionID = "source_version_id", readAt = "read_at", chunkSHA256 = "chunk_sha256"
    }

    static func validate(_ excerpts: [Self], corpus: String?, limit: Int, budget: Int) throws {
        guard excerpts.count <= limit, Set(excerpts.map(\.id)).count == excerpts.count,
              excerpts.isEmpty || corpus?.isEmpty == false else { throw APIError(code: "INVALID_EVIDENCE") }
        var remaining = budget
        for row in excerpts {
            let length = row.quote.unicodeScalars.count
            guard row.id.range(of: #"^E[1-8]$"#, options: .regularExpression) != nil,
                  !row.sourceVersionID.isEmpty, !row.readAt.isEmpty, !row.title.isEmpty,
                  length > 0, length <= remaining, row.start >= 0, row.end > row.start, row.end - row.start == length,
                  row.sha256.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil,
                  CredentialHash.sha256(row.quote) == row.chunkSHA256 else { throw APIError(code: "INVALID_EVIDENCE") }
            remaining -= length
        }
    }
}

public struct EvidenceSearch: Decodable, Sendable {
    public let schemaVersion: String
    public let workspaceID: String
    public let corpusRevisionID: String?
    public let excerpts: [EvidenceExcerpt]
    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version", workspaceID = "workspace_id"
        case corpusRevisionID = "corpus_revision_id", excerpts
    }
    func validate(workspace: String) throws {
        guard schemaVersion == "1", workspaceID == workspace else { throw APIError(code: "INVALID_RESPONSE") }
        try EvidenceExcerpt.validate(excerpts, corpus: corpusRevisionID, limit: 4, budget: 3000)
    }
}

public struct EvidenceReport: Decodable, Sendable {
    public struct Section: Decodable, Sendable {
        public let heading: String
        public let statements: [Statement]
    }
    public struct Statement: Decodable, Sendable {
        public enum Kind: String, Decodable, Sendable { case fact, inference, suggestion }
        public let kind: Kind
        public let text: String
        public let citationIDs: [String]
        enum CodingKeys: String, CodingKey { case kind, text, citationIDs = "citation_ids" }
    }
    public let schemaVersion: String
    public let jobID: String
    public let workspaceID: String
    public let corpusRevisionID: String?
    public let resultRevision: Int
    public let answerStatus: String
    public let watchBrief: BriefResult.WatchBrief
    public let sections: [Section]
    public let limitations: [String]
    public let excerpts: [EvidenceExcerpt]
    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version", jobID = "job_id", workspaceID = "workspace_id"
        case corpusRevisionID = "corpus_revision_id", resultRevision = "result_revision"
        case answerStatus = "answer_status", watchBrief = "watch_brief", sections, limitations, excerpts
    }

    func validate(workspace: String, brief: BriefResult) throws {
        guard schemaVersion == "1", jobID == brief.jobID, workspaceID == workspace, resultRevision > 0,
              ["answered", "insufficient_evidence", "needs_clarification"].contains(answerStatus),
              sections.count <= 5, limitations.count <= 8, watchBrief.bullets.count <= 3,
              answerStatus != "answered" || !watchBrief.bullets.isEmpty else { throw APIError(code: "INVALID_RESPONSE") }
        guard resultRevision == brief.resultRevision, answerStatus == brief.answerStatus, watchBrief == brief.watchBrief else {
            throw APIError(code: "REVISION_CONFLICT", status: 409)
        }
        try EvidenceExcerpt.validate(excerpts, corpus: corpusRevisionID, limit: 8, budget: 6000)
        var used: Set<String> = []
        func check(_ ids: [String], required: Bool) throws {
            guard (!required || !ids.isEmpty), Set(ids).count == ids.count else { throw APIError(code: "INVALID_EVIDENCE") }
            used.formUnion(ids)
        }
        for bullet in watchBrief.bullets { try check(bullet.citationIDs, required: answerStatus == "answered") }
        for section in sections {
            guard section.statements.count <= 4 else { throw APIError(code: "INVALID_RESPONSE") }
            for statement in section.statements { try check(statement.citationIDs, required: statement.kind != .suggestion) }
        }
        guard used == Set(excerpts.map(\.id)) else { throw APIError(code: "INVALID_EVIDENCE") }
    }
}

/// Re-authorize immediately before sending a query. A workspace switch,
/// disconnect or cancelled view invalidates even a successful late reply.
public enum PhoneEvidenceReader {
    @MainActor
    public static func read<Value: Sendable>(client: APIClient, identity: BackendIdentity, deviceID: String,
        workspace: String, secret: String, isCurrent: () -> Bool, fetch: () async throws -> Value) async throws -> Value {
        guard !Task.isCancelled, isCurrent(), client.origin == identity.backendOrigin else { throw WatchCoreError.identityChanged }
        let me = try await client.me(secret: secret)
        guard !Task.isCancelled, isCurrent(), try me.identity(origin: client.origin) == identity,
              me.deviceID == deviceID else { throw WatchCoreError.identityChanged }
        guard me.capabilities.evidence == true, me.allowedWorkspaces.contains(where: { $0.id == workspace }) else {
            throw APIError(code: "SCOPE_DENIED", status: 403)
        }
        let value = try await fetch()
        guard !Task.isCancelled, isCurrent() else { throw WatchCoreError.identityChanged }
        return value
    }
}
