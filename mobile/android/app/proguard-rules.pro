# Google ML Kit Text Recognition: ignore optional script packages declared compileOnly
-keep class com.google.mlkit.** { *; }
-dontwarn com.google.mlkit.**
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
-dontwarn com.google.mlkit.vision.text.latin.**

# Accessible Flutter TTS / speech plugins
-keep class fr.ezymob.accessiblefluttertts.** { *; }
-keep class com.csdcorp.speech_to_text.** { *; }
