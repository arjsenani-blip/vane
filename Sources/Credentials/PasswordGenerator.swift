import Foundation

/// Strong passwords for sign-up forms, in the readable "xxxxxx-xxxxxx-xxxxxx" shape
/// (~71 bits): 18 lowercase letters/digits with one uppercase letter and at least one digit,
/// which satisfies the usual site rules. `SystemRandomNumberGenerator` is a CSPRNG on Apple platforms.
public enum PasswordGenerator {
    public static func strong() -> String {
        var rng = SystemRandomNumberGenerator()
        return strong(using: &rng)
    }

    static func strong<R: RandomNumberGenerator>(using rng: inout R) -> String {
        // No ambiguous characters (0/o, 1/l/i).
        let letters = Array("abcdefghjkmnpqrstuvwxyz"), digits = Array("23456789")
        let pool = letters + digits
        var chars = (0..<18).map { _ in pool.randomElement(using: &rng)! }
        chars[Int.random(in: 0..<18, using: &rng)] = digits.randomElement(using: &rng)!
        var upper = Int.random(in: 0..<18, using: &rng)
        while !chars[upper].isLetter { upper = (upper + 1) % 18 }
        chars[upper] = Character(chars[upper].uppercased())
        let s = String(chars)
        return [s.prefix(6), s.dropFirst(6).prefix(6), s.suffix(6)].joined(separator: "-")
    }
}
