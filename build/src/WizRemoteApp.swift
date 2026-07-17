//
//  SmartRemoteApp.swift
//  SmartRemoteApp
//
//  Created by Aditya Bhadang on 21/05/25.
//

import SwiftUI

@main
struct WizRemoteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async {
            if let window = NSApplication.shared.windows.first {
                let size = NSSize(width: 640, height: 820)
                window.setContentSize(size)
                window.center()
                window.title = "Wonna Home"
                window.styleMask.insert(.resizable) // Optional — remove to lock size
            }
        }
    }
}
