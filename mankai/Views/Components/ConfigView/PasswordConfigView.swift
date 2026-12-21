//
//  PasswordConfigView.swift
//  mankai
//
//  Created by Travis XU on 27/9/2026.
//

import Combine
import SwiftUI

struct PasswordConfigView<ConfigurableObject: Configurable & ObservableObject>: View {
    let configurable: ConfigurableObject
    let config: Config

    var body: some View {
        TextConfigView(configurable: configurable, config: config, isSecure: true)
    }
}
