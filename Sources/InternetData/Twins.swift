// The members the spec marks deprecated are still decoded and handed back until the next major
// version, and the generator marks its own property deprecated, so a plain read of it warns. A
// protocol requirement carries no deprecation, so the read goes through one the generated property
// satisfies, and the build stays free of the warning.

protocol ServesHostedDomains {
    associatedtype Payload
    var hostedDomains: Payload? { get }
}

protocol ServesCohostedDomains {
    associatedtype Payload
    var cohostedDomains: Payload? { get }
}

protocol ServesCapReached {
    var capReached: Bool? { get }
}

extension Components.Schemas.LookupResponse: ServesHostedDomains {}
extension Components.Schemas.AsnLookupResponse: ServesHostedDomains {}
extension Components.Schemas.DomainLookupResponse: ServesCohostedDomains {}
extension Components.Schemas.LookupResponse: ServesCapReached {}
extension Components.Schemas.AsnLookupResponse: ServesCapReached {}
extension Components.Schemas.DomainLookupResponse: ServesCapReached {}

func servedHostedDomains<Body: ServesHostedDomains>(of body: Body) -> Body.Payload? {
    body.hostedDomains
}

func servedCohostedDomains<Body: ServesCohostedDomains>(of body: Body) -> Body.Payload? {
    body.cohostedDomains
}

func servedCapReached<Body: ServesCapReached>(of body: Body) -> Bool? {
    body.capReached
}
