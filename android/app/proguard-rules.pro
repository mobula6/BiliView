-keep class com.dsh.bilinative.core.BiliCore {
    public static final com.dsh.bilinative.core.BiliCore INSTANCE;
    native <methods>;
}
-assumenosideeffects class android.util.Log {
    public static int v(...);
    public static int d(...);
}
-dontwarn okhttp3.**
-dontwarn okio.**
-dontwarn org.conscrypt.**
-dontwarn org.openjsse.**
-dontwarn org.bouncycastle.**
