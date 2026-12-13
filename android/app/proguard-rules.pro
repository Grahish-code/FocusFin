# Release build shrinking (R8). Keep the classes that are reached by name or
# from native code, so the release build behaves exactly like debug.

# Encrypted database (sqflite_sqlcipher -> SQLCipher JNI)
-keep class net.zetetic.** { *; }
-keep class net.sqlcipher.** { *; }

# FocusFin's own Android code: SMS receivers, listener, popup, worker, queue
-keep class com.example.focus_fin.** { *; }

# Background inbox scan
-keep class * extends androidx.work.ListenableWorker { <init>(...); }
