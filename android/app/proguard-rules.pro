-keep class com.dsh.bilinative.core.BiliCore {
    native <methods>;
}
-keepclassmembers class com.dsh.bilinative.core.BiliCore {
    *;
}
-dontwarn okhttp3.**
-dontwarn okio.**
-dontwarn org.conscrypt.**
-dontwarn org.openjsse.**
-dontwarn org.bouncycastle.**
