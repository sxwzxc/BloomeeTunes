# Rust exports these JNI entry points by their JVM names.
-keepclasseswithmembers,allowoptimization class ls.bloomee.musicplayer.haptics.RustHapticAnalyzer {
    native <methods>;
}
-keepclasseswithmembers,allowoptimization class ls.bloomee.musicplayer.StemProcessingService {
    native <methods>;
}
