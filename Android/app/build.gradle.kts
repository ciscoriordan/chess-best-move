plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

val repo = rootProject.projectDir.parentFile
val python = providers.environmentVariable("CHESS_ANDROID_PYTHON").orElse("python3")
val buildAbis = providers.gradleProperty("chessAbis").orElse("arm64-v8a,x86_64").map { it.split(",") }
val generated = layout.buildDirectory.dir("generated/chess")
val bundled = generated.map { it.dir("bundled") }
val classifierAssetsDir = generated.map { it.dir("classifier") }
val nativeLibrariesDir = generated.map { it.dir("jni") }
val model = classifierAssetsDir.map { it.file("PieceClassifier.onnx") }
val fixtureAssetsDir = layout.buildDirectory.dir("generated/test-fixtures")

val compileNative by tasks.registering(Exec::class) {
    inputs.files(fileTree("../native") { exclude(".build/**") }, fileTree(repo.resolve("Packages/ChessCore/Sources")),
        fileTree(repo.resolve("Packages/ChessVision/Sources")), fileTree(repo.resolve("Packages/ChessEngine/Sources/CStockfish")),
        repo.resolve("Packages/ChessCore/Package.swift"), repo.resolve("Packages/ChessVision/Package.swift"),
        rootProject.file("tools/build_native.py"))
    inputs.property("abis", buildAbis)
    outputs.dir(nativeLibrariesDir)
    commandLine(python.get(), rootProject.file("tools/build_native.py"),
        nativeLibrariesDir.get().asFile, "--abis", *buildAbis.get().toTypedArray())
}

val exportClassifier by tasks.registering(Exec::class) {
    inputs.file(rootProject.file("tools/export_classifier.py"))
    inputs.files(repo.resolve("Packages/ChessVision/Sources/ChessVision/Model/PieceClassifier.mlmodelc/model.mil"),
        repo.resolve("Packages/ChessVision/Sources/ChessVision/Model/PieceClassifier.mlmodelc/weights/weight.bin"),
        repo.resolve("Packages/ChessVision/ModelSource/PieceClassifier.json"))
    outputs.file(model)
    commandLine(python.get(), rootProject.file("tools/export_classifier.py"), model.get().asFile)
}

val copyAppAssets by tasks.registering(Copy::class) {
    into(bundled)
    from(repo.resolve("Packages/ChessEngine/Sources/ChessEngine/NNUE")) { into("assets/nnue") }
    from(repo.resolve("Packages/ChessEngine/Sources/CStockfish/stockfish")) {
        include("Copying.txt", "AUTHORS")
        into("assets/licenses/stockfish")
    }
    from(repo.resolve("App/Resources/Fonts")) {
        include("NotoSansSymbols2-OFL.txt", "OleoScript-OFL.txt")
        into("assets/licenses")
    }
    from(repo.resolve("design/fonts/IBMPlexSans-OFL.txt")) { into("assets/licenses") }
    from(repo.resolve("App/Resources/Fonts/NotoSansSymbols2-Regular.ttf")) {
        rename { "chess_pieces.ttf" }
        into("res/font")
    }
    from(repo.resolve("design/fonts/IBMPlexSans-Variable.ttf")) {
        rename { "plex_sans.ttf" }
        into("res/font")
    }
    from(repo.resolve("App/Resources/Assets.xcassets/HomeWordmark.imageset/wordmark@3x.png")) {
        rename { "wordmark.png" }
        into("res/drawable-nodpi")
    }
}

val copyTestFixtures by tasks.registering(Copy::class) {
    from(repo.resolve("TestData/synthetic/synth_00011.png"))
    into(fixtureAssetsDir)
}

android {
    namespace = "com.motomatic.chessbestmove"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.motomatic.chessbestmove"
        minSdk = 26
        targetSdk = 36
        versionCode = 5
        versionName = "1.0.0"
        ndk.abiFilters += buildAbis.get()
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    sourceSets.named("main") {
        assets.srcDirs(bundled.get().dir("assets").asFile, classifierAssetsDir.get().asFile)
        jniLibs.srcDir(nativeLibrariesDir.get().asFile)
        res.srcDir(bundled.get().dir("res").asFile)
    }
    sourceSets.named("androidTest") { assets.srcDir(fixtureAssetsDir.get().asFile) }
    packaging.jniLibs.useLegacyPackaging = false
}

kotlin { jvmToolchain(17) }

tasks.named("preBuild") {
    dependsOn(compileNative, exportClassifier, copyAppAssets)
}
tasks.matching { it.name == "mergeDebugAndroidTestAssets" }.configureEach { dependsOn(copyTestFixtures) }

dependencies {
    implementation("com.android.billingclient:billing-ktx:8.3.0")
    implementation("androidx.activity:activity-compose:1.11.0")
    implementation("androidx.compose.material3:material3:1.4.0")
    implementation("androidx.exifinterface:exifinterface:1.4.2")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.9.4")
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.32.0")
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test.ext:junit:1.1.5")
}
