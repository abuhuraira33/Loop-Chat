# package:jni resolves Kotlin classes and suspend-function signatures by name
# from Dart. If R8 renames these, the JNI lookups fail at runtime with
# NoSuchMethodError (e.g. shared_preferences on startup).
# These rules mirror the consumer rules shipped with jni 1.2.1+.
-keep class kotlin.Unit { *; }
-keep class kotlin.Result { *; }
-keep class kotlin.Result$Failure { *; }
-keep class kotlin.coroutines.Continuation { *; }
-keep class kotlin.coroutines.intrinsics.CoroutineSingletons { *; }
-keep class kotlin.coroutines.intrinsics.IntrinsicsKt { *; }

# The Pigeon-generated shared_preferences bridge is only called through JNI,
# so R8 cannot see any callers and strips it in release builds.
-keep class io.flutter.plugins.sharedpreferences.** { *; }
