import Foundation

public final class LidCloseController: LidCloseControlling {
    private let helperClient: PrivilegedHelperClientProtocol
    private var isWanted = false
    private var updatePending = false
    private var updateOffered = false

    public init(helperClient: PrivilegedHelperClientProtocol = PrivilegedHelperClient()) {
        self.helperClient = helperClient
    }

    public func enable(completion: @escaping (Error?) -> Void) {
        isWanted = true
        helperClient.helperVersion { [weak self] result in
            guard let self else { return }
            if case .success(let version) = result {
                self.updatePending = version != AdrenalineHelperConstants.helperVersion
                self.helperClient.enableLidClosePrevention(completion: completion)
                return
            }
            self.helperClient.installHelper { [weak self] error in
                if let error {
                    completion(error)
                    return
                }
                self?.helperClient.enableLidClosePrevention(completion: completion)
            }
        }
    }

    public func disable(completion: @escaping (Error?) -> Void) {
        isWanted = false
        helperClient.disableLidClosePrevention(completion: completion)
    }

    public func status(completion: @escaping (Result<Bool, Error>) -> Void) {
        helperClient.readLidClosePreventionStatus { [weak self] result in
            completion(result)
            self?.updateHelperIfPending()
        }
    }

    /// Replaces an older helper, which needs a password, only once that helper is already keeping
    /// the Mac awake and has confirmed it: after an automatic app update nobody may be there to
    /// answer. Asked once per launch.
    private func updateHelperIfPending() {
        guard updatePending, isWanted, !updateOffered else { return }
        updateOffered = true
        helperClient.installHelper { [weak self] error in
            guard let self, error == nil else { return }
            self.updatePending = false
            // The new helper has to learn which process it is keeping the Mac awake for.
            if self.isWanted {
                self.helperClient.enableLidClosePrevention { _ in }
            }
        }
    }
}
