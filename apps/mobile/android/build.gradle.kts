allprojects {
    repositories {
        google()
        mavenCentral()
    }
    // razorpay_flutter asks for checkout 1.6.+, which asks for the newest
    // standard-core. Pinned, so that one commit always builds the same app.
    // Raise these together when razorpay_flutter is upgraded.
    configurations.configureEach {
        resolutionStrategy.force(
            "com.razorpay:checkout:1.6.41",
            "com.razorpay:standard-core:1.7.23",
            "com.razorpay:core:1.0.23",
        )
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
