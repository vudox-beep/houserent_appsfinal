# HouseRent Africa — Android R8 / ProGuard Rules
# Keeps reflection-based Flutter, Firebase, Notifications, Crypto, Maps, and Media classes
# while obfuscating and shrinking all other app & library bytecode.

# Flutter core wrapper & plugins
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class io.flutter.plugins.** { *; }
-dontwarn io.flutter.embedding.**

# App entry point
-keep class com.houserent.africa.MainActivity { *; }

# Firebase & Google Play Services / Maps / Location
-keep class com.google.firebase.** { *; }
-keep class com.google.android.gms.** { *; }
-keep class com.google.maps.** { *; }
-dontwarn com.google.firebase.**
-dontwarn com.google.android.gms.**

# Flutter Secure Storage & Tink / AndroidX Security Crypto
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-keep class androidx.security.crypto.** { *; }
-keep class com.google.crypto.tink.** { *; }
-dontwarn com.google.crypto.tink.**

# Flutter Local Notifications (Gson deserialization + scheduled receivers)
-keep class com.dexterous.** { *; }
-keepclassmembers class com.dexterous.** { *; }
-keepattributes *Annotation*, Signature, InnerClasses, EnclosingMethod
-keep class com.google.gson.** { *; }
-keep class * implements com.google.gson.TypeAdapterFactory
-keep class * implements com.google.gson.JsonSerializer
-keep class * implements com.google.gson.JsonDeserializer

# Workmanager & AndroidX Work
-keep class dev.fluttercommunity.workmanager.** { *; }
-keep class androidx.work.** { *; }

# WebView JavaScript interfaces
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

# Video Player / ExoPlayer / Media3
-keep class androidx.media3.** { *; }
-dontwarn androidx.media3.**

# Flutter TTS & File/Image Picker / Share
-keep class com.tundralabs.fluttertts.** { *; }
-keep class dev.fluttercommunity.plus.** { *; }
-keep class com.mr.flutter.plugin.filepicker.** { *; }

# Suppress harmless warnings from optional JVM/Play Core APIs
-dontwarn com.google.android.play.core.**
-dontwarn javax.annotation.**
-dontwarn org.codehaus.mojo.animal_sniffer.**
-dontwarn org.bouncycastle.**
-dontwarn org.conscrypt.**
-dontwarn org.openjsse.**
