import Foundation

extension ModelInput {
    /// A candidate for the model to consider. Only the local resolver can
    /// establish whether this request actually belongs to this collection.
    package var requestAndCollection: (request: Mention, collection: Mention)? {
        Mention.requestAndCollection(in: mentions)
    }
}

extension ModelInput.Mention {
    static func requestAndCollection(in mentions: [Self]) -> (request: Self, collection: Self)? {
        guard mentions.count == 2,
            let request = mentions.first(where: { $0.kind == .request }),
            let collection = mentions.first(where: { $0.kind == .collection }),
            request.name.caseInsensitiveCompare(collection.name) != .orderedSame
        else { return nil }
        return (request, collection)
    }
}

extension AgentReply {
    /// A single request and collection title can denote a qualified request.
    /// Don't silently bind just the parent, a tab or a previously discussed
    /// item. Ask before establishing a new focus, even for a read. In a plan,
    /// distinct steps may explicitly name the two items independently.
    func needsSubjectClarification(
        mentions: [ModelInput.Mention], tools: [AgentCapability],
        discussedAllCollections: Bool = false
    ) -> Bool {
        guard !mentions.isEmpty else { return false }
        let pair = ModelInput.Mention.requestAndCollection(in: mentions)
        let steps: [AgentReply]
        if case .plan(let plan) = self { steps = plan } else { steps = [self] }
        var hasSubject = false
        var qualified = false
        var allCollections = discussedAllCollections
        var runsAllCollections = false
        var literals = [String]()
        for step in steps {
            switch step {
            case .workspace(let action):
                // A named target must not disappear into a workspace-wide
                // dispatch, including a run through a previous reference.
                if action.source != .previous { allCollections = action.source == .allCollections }
                if allCollections, action.intent != nil { runsAllCollections = true }
                // A prior qualified lookup cannot lend its request name to
                // a later run of the parent. A continuation may keep the
                // discussed item or repeat the complete qualified target.
                if pair != nil, qualified, action.intent != nil, action.source != .previous,
                    action.collection.isEmpty
                {
                    return true
                }
                if !action.collection.isEmpty { qualified = true }
                switch action.source {
                case .attachment, .unspecified: continue
                case .request, .collection, .named:
                    // A missing literal already requires a manual choice.
                    guard !action.name.isEmpty else { continue }
                case .current, .previous, .allCollections, .address: break
                }
            case .application(let call):
                guard let tool = tools.first(where: { $0.id == call.tool }),
                    tool.referenceKind != nil
                else { continue }
                allCollections = false
                if !call.collection.isEmpty { qualified = true }
                // A move, rename or creation can use a title as a value
                // instead of qualifying a target. Numeric settings cannot.
                if tool.valueFormat == .integer {
                    hasSubject = true
                    if call.reference == nil { literals += [call.target, call.collection] }
                    continue
                }
            case .edit: allCollections = false
            default: continue
            }
            hasSubject = true
            literals += step.argumentLiterals
        }
        return hasSubject && (pair != nil || runsAllCollections)
            && mentions.contains { mention in
                !literals.contains { $0.caseInsensitiveCompare(mention.name) == .orderedSame }
            }
    }
}
