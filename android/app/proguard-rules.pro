# Room creates its generated database implementation through reflection.
# The transitive Room version only keeps the class; R8 full mode also needs
# the no-argument constructor (including WorkManager's WorkDatabase_Impl).
-keep class * extends androidx.room.RoomDatabase {
    public <init>();
}

# ML Kit discovers these registrars by name from AndroidManifest metadata.
# Its transitive Firebase rules also omit the constructor in R8 full mode.
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    public <init>();
}
