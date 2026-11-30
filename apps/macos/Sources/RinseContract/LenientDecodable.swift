/// 取值集合开放的契约枚举：不认识的原始值解码成 `unknown`，而不是让整份载荷解码失败。
///
/// 契约规定新增取值要升 `schema_version`，那时 ``ContractCodec`` 会先一步拒绝整份载荷；
/// 这里是第二道：即使内核忘了升版本，界面也只是把那一项显示成「未知」。
package protocol LenientDecodable: Decodable, RawRepresentable, Sendable where RawValue == String {
    /// 不认识的取值落到这里。
    static var unknown: Self { get }
}

extension LenientDecodable {
    package init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? Self.unknown
    }
}
