# Keep generic type signatures and Gson TypeToken for flutter_local_notifications.
# Without these rules, R8 strips generic metadata in release APKs and causes
# `java.lang.RuntimeException: Missing type parameter` inside
# FlutterLocalNotificationsPlugin.loadScheduledNotifications / saveScheduledNotification,
# silently breaking all scheduled/autonomous notifications!
-keepattributes Signature
-keepattributes *Annotation*
-keepattributes InnerClasses,EnclosingMethod

-keep class com.dexterous.** { *; }
-keep class com.google.gson.reflect.TypeToken { *; }
-keep class * extends com.google.gson.reflect.TypeToken
-keep public class * implements java.lang.reflect.Type

# Keep pdfx / Pdfium JNI bindings
-keep class io.scer.pdfx.** { *; }
-keep class com.shockwave.pdfium.** { *; }

# Optional Play Core deferred-components classes referenced by Flutter embedding
-dontwarn com.google.android.play.core.**
