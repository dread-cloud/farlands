// The Paper plugin: joins Roblox players to the server as real players.
dependencies {
    implementation(project(":bridge"))
    compileOnly(libs.paper.api)
    implementation(libs.mcprotocollib) {
        exclude(group = "net.raphimc") // signs in to Microsoft accounts; we never do
    }
}

// Libraries the server already has. Netty must be the server's own copy, or in-server connections can't meet.
val fromServer = listOf("io.netty", "com.google.code.gson", "org.slf4j", "net.kyori", "it.unimi.dsi", "com.nukkitx.fastutil",
    "org.jspecify", "org.checkerframework", "com.google.errorprone")

tasks.processResources {
    val v = project.version.toString()
    inputs.property("version", v)
    filesMatching("paper-plugin.yml") { expand("version" to v) }
}

tasks.jar {
    archiveBaseName = "Farlands"
    destinationDirectory = rootProject.layout.projectDirectory.dir("dist")
    duplicatesStrategy = DuplicatesStrategy.EXCLUDE
    val libs = configurations.runtimeClasspath.get().incoming.artifactView {
        componentFilter { id -> id !is ModuleComponentIdentifier || id.group !in fromServer }
    }.files
    dependsOn(libs)
    from({ libs.map { zipTree(it) } })
    exclude("META-INF/*.SF", "META-INF/*.RSA", "META-INF/*.DSA", "module-info.class", "META-INF/versions/*/module-info.class")
    from(rootProject.file("NOTICE.md"))
}

// The only things in src/test are tools for scripts/e2e.sh, which needs a real server.
tasks.test { enabled = false }

// scripts/e2e.sh runs the test tools with this.
tasks.register("testClasspath") {
    val cp = sourceSets.test.get().runtimeClasspath
    dependsOn(cp)
    doLast { println(cp.asPath) }
}
