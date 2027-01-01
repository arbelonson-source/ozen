set -eu
mkdir -p jvm/gradle jvm/core/src/main/kotlin
cp android/gradle/libs.versions.toml jvm/gradle/
sed '/include(":app")/d' android/settings.gradle.kts >jvm/settings.gradle.kts
cp -r android/core/src/main/kotlin/* jvm/core/src/main/kotlin/
w=android/app/src/main/kotlin/com/arbelonson/ozen/whisper
cp "$w"/WhisperCpp{,Passes}.kt scripts/arm-eight/Arm.kt jvm/core/src/main/kotlin/
sed '/^import android/d; s/private constructor/constructor/; /    companion object/,$d' "$w/SileroVoiceScorer.kt" >jvm/core/src/main/kotlin/SileroVoiceScorer.kt
echo '}' >>jvm/core/src/main/kotlin/SileroVoiceScorer.kt
sed '/^tasks.test/,$d' android/core/build.gradle.kts >jvm/core/build.gradle.kts
cat >>jvm/core/build.gradle.kts <<'GRADLE'
tasks.register("prepareArm") {
    dependsOn("classes")
    val path = sourceSets["main"].runtimeClasspath
    doLast { file("../../classpath").writeText(path.asPath) }
}
GRADLE
android/gradlew -p jvm --no-daemon --max-workers=2 -Dorg.gradle.jvmargs=-Xmx2g :core:prepareArm
