-dontobfuscate

-keepclassmembers class * extends androidx.room.RoomDatabase {
    <init>();
}
-keepclassmembers class * extends androidx.work.InputMerger {
    <init>();
}

-keep class com.k2fsa.sherpa.onnx.Online** { *; }
-keep class com.k2fsa.sherpa.onnx.**Config { *; }
