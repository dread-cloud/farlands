// Plain Java: the web side of the bridge and the wire format. No Paper or Minecraft imports.
dependencies {
    compileOnly(libs.gson) // the server provides it
    testImplementation(libs.gson)
    testImplementation(platform(libs.junit.bom))
    testImplementation(libs.junit.jupiter)
    testRuntimeOnly(libs.junit.launcher)
}
