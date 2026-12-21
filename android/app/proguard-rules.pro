# Keep NewPipeExtractor Rhino JS runtime
-keep class org.mozilla.javascript.** { *; }
-keep class org.mozilla.classfile.ClassFileWriter
-dontwarn org.mozilla.javascript.tools.**

# Keep Kotlinx Serialization models
-keepattributes *Annotation*, InnerClasses
-dontnote kotlinx.serialization.AnnotationsKt
-keepclassmembers class kotlinx.serialization.json.** {
    *** Companion;
}
-keepclasseswithmembers class kotlinx.serialization.json.** {
    kotlinx.serialization.KSerializer serializer(...);
}
-keep,includedescriptorclasses class org.titube.**$$serializer { *; }
-keepclassmembers class org.titube.** {
    *** Companion;
}
-keepclasseswithmembers class org.titube.** {
    kotlinx.serialization.KSerializer serializer(...);
}
