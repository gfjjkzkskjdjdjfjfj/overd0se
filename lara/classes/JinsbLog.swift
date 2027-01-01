//
//  JinsbLog.swift
//  overd0se
//
//  C bridge: jinsb stack logs -> overd0se log view.
//

import Foundation

@_cdecl("lara_swift_log")
public func lara_swift_log(_ cstr: UnsafePointer<CChar>?) {
    guard let cstr else { return }
    let line = String(cString: cstr)
    DispatchQueue.main.async {
        laramgr.shared.logmsg("[jinsb] \(line)")
    }
}
