# The Flutter Gradle plugin adds this file to release builds, which R8 shrinks.

# Razorpay Checkout: its web view calls into these classes by name.
-keep class com.razorpay.** { *; }
-keepattributes *Annotation*
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}
-keepclasseswithmembers class * {
    public void onPayment*(...);
}
-dontwarn com.razorpay.**
-dontwarn proguard.annotation.**

# flutter_local_notifications stores scheduled notifications with Gson, which
# reads class and field names, so that they survive a restart of the phone.
-keep class com.dexterous.** { *; }
-keepattributes Signature

# Compile-time annotations referenced by Tink (flutter_secure_storage).
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**
