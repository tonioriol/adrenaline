import Foundation

public final class LidCloseController: LidCloseControlling {
    private let helperClient: PrivilegedHelperClientProtocol
    private let retryDelay: TimeInterval
    private var isWanted = false
    private var updatePending = false
    private var updateOffered = false
    private var isUpdating = false
    /// A turn-on that found no helper answering while the new one replaced it.
    private var enableAfterUpdate: (() -> Void)?

    public init(helperClient: PrivilegedHelperClientProtocol = PrivilegedHelperClient(), retryDelay: TimeInterval = 2) {
        self.helperClient = helperClient
        self.retryDelay = retryDelay
    }

    public func enable(completion: @escaping (Error?) -> Void) {
        isWanted = true
        let finish: (Error?) -> Void = { [weak self] error in
            if error != nil { self?.isWanted = false }
            completion(error)
        }
        helperClient.helperVersion { [weak self] result in
            guard let self else { return }
            if case .success(let version) = result {
                self.updatePending = version != AdrenalineHelperConstants.helperVersion
                self.helperClient.enableLidClosePrevention(completion: finish)
                return
            }
            if self.isUpdating {
                self.enableAfterUpdate = { [weak self] in self?.enable(completion: completion) }
                return
            }
            self.helperClient.installHelper { [weak self] error in
                if let error {
                    finish(error)
                    return
                }
                self?.helperClient.enableLidClosePrevention(completion: finish)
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
        isUpdating = true
        helperClient.installHelper { [weak self] error in
            guard let self else { return }
            self.isUpdating = false
            if let enableAfterUpdate = self.enableAfterUpdate {
                self.enableAfterUpdate = nil
                enableAfterUpdate()
                return
            }
            guard error == nil else { return }
            self.updatePending = false
            // The new helper has to learn which process it is keeping the Mac awake for, and a
            // turn-off made while it replaced the old one may have reached neither.
            if self.isWanted {
                self.helperClient.enableLidClosePrevention { [weak self] error in
                    guard let self, let error, self.isWanted else { return }
                    NSLog("Adrenaline: new helper did not take over, trying again: \(error.localizedDescription)")
                    DispatchQueue.main.asyncAfter(deadline: .now() + self.retryDelay) { [weak self] in
                        guard let self, self.isWanted else { return }
                        self.helperClient.enableLidClosePrevention { error in
                            guard let error else { return }
                            NSLog("Adrenaline: new helper did not take over: \(error.localizedDescription)")
                        }
                    }
                }
            } else {
                self.helperClient.disableLidClosePrevention { _ in }
            }
        }
    }
}
