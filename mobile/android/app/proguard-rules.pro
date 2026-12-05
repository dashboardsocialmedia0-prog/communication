# Flutter & Dart
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Audio, Recording, Speech-to-Text, TTS
-keep class com.llfbandit.record.** { *; }
-keep class com.ryanheise.** { *; }
-keep class com.csdcorp.speech_to_text.** { *; }
-keep class com.tundralabs.fluttertts.** { *; }

# Secure Storage, Notifications, Permissions, Firebase
-keep class com.it_nomads.** { *; }
-keep class com.dexterous.** { *; }
-keep class com.google.firebase.** { *; }
-keep class io.flutter.plugins.firebase.** { *; }
-keep class com.baseflow.** { *; }

# Preserve generics, inner classes, and annotations for reflection/serialization
-keepattributes Signature,InnerClasses,EnclosingMethod,*Annotation*

# Suppress benign optional dependency warnings
-dontwarn com.google.android.play.core.**
-dontwarn okhttp3.**
-dontwarn okio.**
-dontwarn javax.annotation.**
