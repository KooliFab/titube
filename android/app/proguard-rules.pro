# Keep NewPipeExtractor Rhino JS runtime
-keep class org.mozilla.javascript.** { *; }
-keep class org.mozilla.classfile.ClassFileWriter
-dontwarn org.mozilla.javascript.tools.**
# Parts of Rhino for desktop Java, which Android lacks and the extractor never uses
-dontwarn java.beans.**
-dontwarn javax.script.**
-dontwarn jdk.dynalink.**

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

# Cars and other media browsers send this class by name when they search
-keep class android.support.v4.os.ResultReceiver { *; }
