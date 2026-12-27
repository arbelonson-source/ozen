import AVFoundation

extension AVAudioSession.CategoryOptions {
    static var bluetoothHandsFree: AVAudioSession.CategoryOptions {
        #if compiler(>=6.2)
        .allowBluetoothHFP
        #else
        .allowBluetooth
        #endif
    }
}
