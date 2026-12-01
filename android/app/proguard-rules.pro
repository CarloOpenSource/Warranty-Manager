# Flutter wrapper
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.**  { *; }
-keep class io.flutter.util.**  { *; }
-keep class io.flutter.view.**  { *; }
-keep class io.flutter.**  { *; }
-keep class io.flutter.embedding.engine.** { *; }
-keep class io.flutter.embedding.android.** { *; }

# GeneratedPluginRegistrant
-keep class io.flutter.plugins.GeneratedPluginRegistrant { *; }

# shared_preferences
-keep class io.flutter.plugins.sharedpreferences.** { *; }

# path_provider
-keep class io.flutter.plugins.pathprovider.** { *; }

# flutter_local_notifications - alle Klassen inkl. Receiver
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keep class com.dexterous.flutterlocalnotifications.ActionBroadcastReceiver { *; }
-keep class com.dexterous.flutterlocalnotifications.ScheduledNotificationBootReceiver { *; }
-keep class com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver { *; }

# timezone
-keep class com.google.android.gms.** { *; }
-keep class org.threeten.bp.** { *; }
-keep class java.time.** { *; }

# flutter_timezone
-keep class com.pichillilorenzo.fluttertimezone.** { *; }

# package_info_plus
-keep class dev.fluttercommunity.plus.packageinfo.** { *; }

# device_calendar
-keep class com.builttoroam.devicecalendar.** { *; }

# image_picker
-keep class io.flutter.plugins.imagepicker.** { *; }

# file_picker
-keep class com.mr.flutter.plugin.filepicker.** { *; }

# share_plus
-keep class dev.fluttercommunity.plus.share.** { *; }

# archive
-keep class com.kreative.koru.archive.** { *; }
-keep class com.kreative.koru.unarchiver.** { *; }

# flutter_screenutil
-keep class com.youlong.flutter_screenutil.** { *; }

# printing
-keep class dev.fluttercommunity.plus.printing.** { *; }

# pdf
-keep class com.github.barteksc.pdfviewer.** { *; }
-keep class com.itextpdf.** { *; }

# url_launcher
-keep class io.flutter.plugins.urllauncher.** { *; }

# google_mlkit_text_recognition
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.tasks.** { *; }
-keep class com.google.android.gms.common.** { *; }
-keep class com.google.android.gms.vision.** { *; }

# google_mlkit_entity_extraction
-keep class com.google.mlkit.vision.text.** { *; }

# Keep annotations
-keepattributes *Annotation*
-keepattributes Signature
-keepattributes EnclosingMethod

# Keep all classes that implement Parcelable (needed for Android IPC)
-keep class * implements android.os.Parcelable {
    public static final ** CREATOR;
}

# Keep all enums
-keepclassmembers enum * {
    public static **[] values();
    public static ** valueOf(java.lang.String);
}

# Don't warn about missing classes in optional dependencies
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

# Google Play Core (SplitCompat, SplitInstall) - optional, not bundled
-dontwarn com.google.android.play.core.splitcompat.**
-dontwarn com.google.android.play.core.splitinstall.**
-dontwarn com.google.android.play.core.tasks.**

# Keep Flutter's JNI bridge
-keep class io.flutter.embedding.engine.dart.** { *; }

# Keep MainActivity
-keep class com.example.garantiemanager.MainActivity { *; }

# Keep all classes with native methods (JNI bridge)
-keepclasseswithmembernames class * {
    native <methods>;
}

# Keep callback/entry-point methods called via reflection
-keepclassmembers class * {
    public static void notificationTapBackground(...);
}

# Keep all classes accessed via reflection (serialization, etc.)
-keepclassmembers class * implements java.io.Serializable {
    static final long serialVersionUID;
    private static final java.io.ObjectStreamField[] serialPersistentFields;
    private void writeObject(java.io.ObjectOutputStream);
    private void readObject(java.io.ObjectInputStream);
    java.lang.Object writeReplace();
    java.lang.Object readResolve();
}

# WorkManager (androidx.work) - wird via InitializationProvider gestartet
-keep class androidx.work.** { *; }
-keep class androidx.startup.** { *; }

# Room Database (wird von WorkManager intern genutzt)
-keep class androidx.room.** { *; }
-keep class androidx.sqlite.** { *; }

# InitializationProvider & App Startup
-keep class androidx.startup.InitializationProvider { *; }

# Room Entity/DAO/Database Annotations
-keep @androidx.room.Entity class * { *; }
-keep @androidx.room.Dao class * { *; }
-keep @androidx.room.Database class * { *; }
-keep @androidx.room.TypeConverters class * { *; }

# Kotlin Coroutines (nutzt WorkManager)
-keep class kotlinx.coroutines.** { *; }

# ListenableFuture (Guava/WorkManager)
-keep class com.google.common.util.concurrent.** { *; }