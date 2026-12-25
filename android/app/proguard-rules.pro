-dontobfuscate

-keepclassmembers class * extends androidx.room.RoomDatabase {
    <init>();
}
-keepclassmembers class * extends androidx.work.InputMerger {
    <init>();
}
