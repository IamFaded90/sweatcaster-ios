"""Generate the small, standalone Xcode project using only Python's standard library."""
import os
import hashlib
import json
import re
from pathlib import Path
import plistlib

base = Path(__file__).resolve().parents[1]
folder = base / "EngineLab"
project = base / "FadedEngine.xcodeproj"
project.mkdir(exist_ok=True)
# A package's own lockfile is ignored when the app is the resolution root.
# Reuse the production voice pins, including the two transitive main branches.
voice_pins = json.loads((base/"Dependencies/ClonedVoiceRuntime/Package.resolved").read_text(encoding="utf-8"))["pins"]
core_manifest = (base/"Dependencies/PhoneAgentCore/Package.swift").read_text(encoding="utf-8")
grdb = re.search(r'\.package\(url:\s*"([^"]+/GRDB\.swift\.git)",\s*revision:\s*"([0-9a-f]{40})"\)',core_manifest)
assert grdb and all(re.fullmatch(r"[a-f0-9]{40}",p["state"]["revision"]) for p in voice_pins)
pins = voice_pins + [{"identity":"grdb.swift","kind":"remoteSourceControl",
                      "location":grdb[1],"state":{"revision":grdb[2]}}]
soup_url = "https://github.com/scinfu/SwiftSoup.git"
soup_revision = "55eb40465437a832f1d1c8b633fae1ee4adac5f4"
pins.append({"identity":"swiftsoup","kind":"remoteSourceControl","location":soup_url,"state":{"revision":soup_revision}})
assert len({pin["identity"] for pin in pins}) == len(pins)
swiftpm = project/"project.xcworkspace/xcshareddata/swiftpm"
swiftpm.mkdir(parents=True,exist_ok=True)
(swiftpm/"Package.resolved").write_text(json.dumps({
    "pins":sorted(pins,key=lambda pin:pin["identity"]),"version":2
},indent=2)+"\n", encoding="utf-8")
objects = {}
def key(s):
    return hashlib.sha256(s.encode()).hexdigest().upper()[:24]
def obj(label, typ, **properties):
    ident = key(label)
    assert ident not in objects
    objects[ident] = dict(isa=typ, **properties)
    return ident
def config(scope, settings):
    refs = []
    for name in ("Debug","Release"):
        refs.append(obj(scope+name,"XCBuildConfiguration",name=name,buildSettings=settings))
    return obj(scope,"XCConfigurationList",buildConfigurations=refs,defaultConfigurationIsVisible=0,defaultConfigurationName="Release")
def file(path,kind):
    return obj(path,"PBXFileReference",lastKnownFileType=kind,path=path,sourceTree="<group>")
def phase(name, entries):
    return obj(name,"PBX"+name+"BuildPhase",buildActionMask=2147483647,files=entries,runOnlyForDeploymentPostprocessing=0)

files = []
sources = []
resources = []
paths = sorted(str(p.relative_to(base).as_posix()) for p in folder.glob("*.swift"))
paths.extend("App/"+f+".swift" for f in ["GGUFPhoneRuntime","Dolphin8B","Qwen35HauhauCS","PhoneMemoryBudget",
                                           "GGUFModelDownloads","ModelTransferPolicy"])
for path in paths+["EngineLab/Assets.xcassets","EngineLab/Mascot","docs/OffGridToolRouter-LICENSE.txt"]:
    assert (base/path).exists()
    is_source = path.endswith(".swift")
    ref = file(path, "sourcecode.swift" if is_source else "folder.assetcatalog" if path.endswith(".xcassets")
               else "folder" if (base/path).is_dir() else "text")
    files.append(ref)
    (sources if is_source else resources).append(obj("compile"+path,"PBXBuildFile",fileRef=ref))

packages,products,link = [],[],[]
for path,product in [("Dependencies/PhoneAgentCore","PhoneAgentCore"),("EngineLab/Runtime","FadedAILlamaRuntime"),
                     ("Dependencies/ClonedVoiceRuntime","FadedAICloneRuntime"),("EngineLab/SuperRuntime","LabSuperRuntime")]:
    package = obj(path,"XCLocalSwiftPackageReference",relativePath=path)
    packages.append(package)
    prod = obj(product,"XCSwiftPackageProductDependency",package=package,productName=product)
    products.append(prod)
    link.append(obj("link"+product,"PBXBuildFile",productRef=prod))
soup = obj("swiftsoup","XCRemoteSwiftPackageReference",repositoryURL=soup_url,
           requirement={"kind":"revision","revision":soup_revision})
packages.append(soup)
soup_product = obj("SwiftSoupProduct","XCSwiftPackageProductDependency",package=soup,productName="SwiftSoup")
products.append(soup_product)
link.append(obj("linkSwiftSoup","PBXBuildFile",productRef=soup_product))
media = obj("media-generation-kit","XCRemoteSwiftPackageReference",
            repositoryURL="https://github.com/drawthingsai/media-generation-kit.git",
            requirement={"kind":"revision","revision":"37e0b70092ad1a0c1d4c6b24f16e17b73f1b1fb3"})
packages.append(media)
product = obj("MediaGenerationKit","XCSwiftPackageProductDependency",package=media,productName="MediaGenerationKit")
products.append(product)
link.append(obj("linkMediaGenerationKit","PBXBuildFile",productRef=product))
app = obj("app","PBXFileReference",explicitFileType="wrapper.application",includeInIndex=0,path="FadedEngine.app",sourceTree="BUILT_PRODUCTS_DIR")
product_group = obj("products","PBXGroup",children=[app],name="Products",sourceTree="<group>")
group = obj("group","PBXGroup",children=files+[product_group],sourceTree="<group>")
target = obj("target","PBXNativeTarget",name="FadedEngine",productName="FadedEngine",productReference=app,
    productType="com.apple.product-type.application",dependencies=[],buildRules=[],packageProductDependencies=products,
    buildPhases=[phase("Sources",sources),phase("Frameworks",link),phase("Resources",resources)],
    buildConfigurationList=config("app-config",dict(
        PRODUCT_BUNDLE_IDENTIFIER="com.kellyvv.phoneclaw",PRODUCT_NAME="FadedEngine",SWIFT_VERSION="5.0",
        TARGETED_DEVICE_FAMILY="1",IPHONEOS_DEPLOYMENT_TARGET="18.0",MARKETING_VERSION="0.1.0",CURRENT_PROJECT_VERSION="1",
        GENERATE_INFOPLIST_FILE="YES",INFOPLIST_FILE="EngineLab/Lab-Info.plist",INFOPLIST_KEY_CFBundleDisplayName="FadedAI Test",
        INFOPLIST_KEY_NSCameraUsageDescription="Tag et foto til samtalen eller scan en parringskode til bottens computer.",
        INFOPLIST_KEY_NSMicrophoneUsageDescription="Tal med botten eller optag en stemmeprøve i Stemmestudiet. Lyden behandles på denne iPhone.",
        INFOPLIST_KEY_NSSpeechRecognitionUsageDescription="Omsæt tale til tekst på denne iPhone, når du starter en stemmesamtale.",
        INFOPLIST_KEY_NSLocalNetworkUsageDescription="Forbind til din parrede FadedAI-pc for at åbne bottens private computer eller hente en godkendt forbindelse.",
        INFOPLIST_KEY_UILaunchScreen_Generation="YES",INFOPLIST_KEY_UIApplicationSceneManifest_Generation="YES",
        INFOPLIST_KEY_UISupportedInterfaceOrientations="UIInterfaceOrientationPortrait",
        ASSETCATALOG_COMPILER_APPICON_NAME="AppIcon",LD_RUNPATH_SEARCH_PATHS=["$(inherited)","@executable_path/Frameworks"],
        CODE_SIGN_ENTITLEMENTS="EngineLab/Engine.entitlements",SUPPORTED_PLATFORMS="iphoneos iphonesimulator")))
root = obj("root","PBXProject",attributes=dict(LastUpgradeCheck="2600"),
    buildConfigurationList=config("proj-config",dict(SDKROOT="iphoneos",IPHONEOS_DEPLOYMENT_TARGET="18.0",
        CLANG_ENABLE_MODULES="YES",SWIFT_VERSION="5.0",SWIFT_OPTIMIZATION_LEVEL="-Onone",DEBUG_INFORMATION_FORMAT="dwarf")),
    compatibilityVersion="Xcode 14.0",developmentRegion="da",hasScannedForEncodings=0,knownRegions=["da","en","Base"],
    mainGroup=group,productRefGroup=product_group,packageReferences=packages,projectDirPath="",projectRoot="",targets=[target])
# The AltStore update always uses the single-target default. Only generate
# the extension for a separately provisioned, signed Xcode archive.
if os.environ.get("LAB_SHARE_EXTENSION") == "1":
    group_request = {"com.apple.security.application-groups":["group.com.kellyvv.phoneclaw.testshare"]}
    for name, request in [("Share", group_request), ("Host", {**group_request,
            "com.apple.developer.kernel.increased-memory-limit":True})]:
        (project/f"{name}.entitlements").write_bytes(plistlib.dumps(request))
    (project/"ShareInfo.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier":"$(PRODUCT_BUNDLE_IDENTIFIER)", "CFBundleName":"$(PRODUCT_NAME)",
        "CFBundleExecutable":"$(EXECUTABLE_NAME)", "CFBundleDisplayName":"FadedAI Test",
        "CFBundlePackageType":"XPC!", "CFBundleInfoDictionaryVersion":"6.0",
        "CFBundleShortVersionString":"$(MARKETING_VERSION)", "CFBundleVersion":"$(CURRENT_PROJECT_VERSION)",
        "NSExtension":{
            "NSExtensionPointIdentifier":"com.apple.share-services",
            "NSExtensionPrincipalClass":"$(PRODUCT_MODULE_NAME).ShareController",
            "NSExtensionAttributes":{"NSExtensionActivationRule":{
                "NSExtensionActivationSupportsText":True, "NSExtensionActivationSupportsWebURLWithMaxCount":1}}}
    }))
    slot = file("EngineLab/Share/LabSharedSlot.swift", "sourcecode.swift")
    controller = file("EngineLab/Share/ShareController.swift", "sourcecode.swift")
    objects[group]["children"].extend([slot,controller])
    sources.append(obj("host-slot","PBXBuildFile",fileRef=slot))
    for mode in ("Debug","Release"):
        settings = objects[key("app-config"+mode)]["buildSettings"]
        settings.update(SWIFT_ACTIVE_COMPILATION_CONDITIONS="$(inherited) LAB_SHARE_EXTENSION",
                        CODE_SIGN_ENTITLEMENTS="FadedEngine.xcodeproj/Host.entitlements")
    extension = obj("share-product","PBXFileReference",explicitFileType="wrapper.app-extension",
        includeInIndex=0,path="TestShare.appex",sourceTree="BUILT_PRODUCTS_DIR")
    objects[product_group]["children"].append(extension)
    ext_phase = obj("share-sources","PBXSourcesBuildPhase",buildActionMask=2147483647,
        files=[obj("ext-slot","PBXBuildFile",fileRef=slot),obj("ext-controller","PBXBuildFile",fileRef=controller)],
        runOnlyForDeploymentPostprocessing=0)
    ext_target = obj("share-target","PBXNativeTarget",name="TestShare",productName="TestShare",
        productType="com.apple.product-type.app-extension",productReference=extension,
        dependencies=[],buildRules=[],buildPhases=[ext_phase],
        buildConfigurationList=config("share-config",dict(
            PRODUCT_BUNDLE_IDENTIFIER="com.kellyvv.phoneclaw.TestShare",PRODUCT_NAME="TestShare",
            TARGETED_DEVICE_FAMILY="1",IPHONEOS_DEPLOYMENT_TARGET="18.0",MARKETING_VERSION="0.1.0",
            CURRENT_PROJECT_VERSION="1",SKIP_INSTALL="YES",APPLICATION_EXTENSION_API_ONLY="YES",
            INFOPLIST_FILE="FadedEngine.xcodeproj/ShareInfo.plist",
            CODE_SIGN_ENTITLEMENTS="FadedEngine.xcodeproj/Share.entitlements",
            LD_RUNPATH_SEARCH_PATHS=["$(inherited)","@executable_path/Frameworks","@executable_path/../../Frameworks"])))
    objects[root]["targets"].append(ext_target)
    proxy = obj("share-proxy","PBXContainerItemProxy",containerPortal=root,proxyType=1,
                remoteGlobalIDString=ext_target,remoteInfo="TestShare")
    objects[target]["dependencies"].append(obj("share-dep","PBXTargetDependency",target=ext_target,targetProxy=proxy))
    embedded = obj("share-embed","PBXBuildFile",fileRef=extension,settings={"ATTRIBUTES":["RemoveHeadersOnCopy"]})
    objects[target]["buildPhases"].append(obj("share-copy","PBXCopyFilesBuildPhase",
        buildActionMask=2147483647,dstPath="",dstSubfolderSpec=13,files=[embedded],
        name="Embed App Extensions",runOnlyForDeploymentPostprocessing=0))

def pbx(value):
    if isinstance(value,dict):
        return "{ "+" ".join(f"{k} = {pbx(v)};" for k,v in value.items())+" }"
    if isinstance(value,list):
        return "("+" ".join(pbx(i)+"," for i in value)+")"
    return json.dumps(value,ensure_ascii=False)
(project/"project.pbxproj").write_text("// !$*UTF8*$!\n{\narchiveVersion = 1;\nclasses = {};\nobjectVersion = 56;\nobjects = {\n"+"\n".join(f"{k} = {pbx(v)};" for k,v in objects.items())+"\n};\nrootObject = "+root+";\n}\n", encoding="utf-8")
schemes=project/"xcshareddata/xcschemes"
schemes.mkdir(parents=True,exist_ok=True)
(schemes/"FadedEngine.xcscheme").write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2600" version="1.7">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
<BuildActionEntries>
<BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="FadedEngine.app" BlueprintName="FadedEngine" ReferencedContainer="container:FadedEngine.xcodeproj"/>
</BuildActionEntry></BuildActionEntries></BuildAction>
<ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''',encoding="utf-8")
(folder/"Engine.entitlements").write_bytes(plistlib.dumps({"com.apple.developer.kernel.increased-memory-limit":True}))
# Only the explicitly paired local IPv4 ranges allowed by LabComputerInvite.
# All provider and catalog URLs still require HTTPS. The PC payload is AEAD sealed.
google_client = os.environ.get("GOOGLE_IOS_CLIENT_ID", "").strip()
google_settings = {}
if google_client:
    if not re.fullmatch(r"[0-9]+-[A-Za-z0-9-]+\.apps\.googleusercontent\.com", google_client):
        raise ValueError("Invalid Google iOS client ID")
    scheme = ".".join(reversed(google_client.split(".")))
    google_settings = {"GIDClientID": google_client, "CFBundleURLTypes": [{"CFBundleURLSchemes": [scheme]}]}
(folder/"Lab-Info.plist").write_bytes(plistlib.dumps({
    "CFBundleDocumentTypes":[{"CFBundleTypeName":"Tekst til kladde", "CFBundleTypeRole":"Viewer",
        "LSHandlerRank":"Alternate","LSItemContentTypes":["public.plain-text","com.adobe.pdf"]}],
    "LSSupportsOpeningDocumentsInPlace":True,
    "NSLocationWhenInUseUsageDescription":"Hjem beregner solens højde på din iPhone ud fra din omtrentlige placering.",
    **google_settings,
    "NSFaceIDUsageDescription": "Lås din private chat op på iPhone.",
    "NSAppTransportSecurity": {"NSExceptionDomains": {
        network: {"NSExceptionAllowsInsecureHTTPLoads": True}
        for network in ("10.0.0.0/8","172.16.0.0/12","192.168.0.0/16","100.64.0.0/10")
    }}
}))
print("EngineLab",len(sources),"Swift files",len(objects),"objects",len(products),"packages")
