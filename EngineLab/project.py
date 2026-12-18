"""Generate the small, standalone Xcode project using only Python's standard library."""
import hashlib
import json
from pathlib import Path
import plistlib

base = Path(__file__).resolve().parents[1]
folder = base / "EngineLab"
project = base / "FadedEngine.xcodeproj"
project.mkdir(exist_ok=True)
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
paths.extend("App/"+f+".swift" for f in ["GGUFPhoneRuntime","Dolphin8B","Qwen35HauhauCS","PhoneMemoryBudget"])
for path in paths+["EngineLab/Assets.xcassets","docs/OffGridToolRouter-LICENSE.txt"]:
    assert (base/path).exists()
    is_source = path.endswith(".swift")
    ref = file(path, "sourcecode.swift" if is_source else "folder.assetcatalog" if path.endswith(".xcassets") else "text")
    files.append(ref)
    (sources if is_source else resources).append(obj("compile"+path,"PBXBuildFile",fileRef=ref))

packages,products,link = [],[],[]
for path,product in [("Dependencies/PhoneAgentCore","PhoneAgentCore"),("EngineLab/Runtime","FadedAILlamaRuntime")]:
    package = obj(path,"XCLocalSwiftPackageReference",relativePath=path)
    packages.append(package)
    prod = obj(product,"XCSwiftPackageProductDependency",package=package,productName=product)
    products.append(prod)
    link.append(obj("link"+product,"PBXBuildFile",productRef=prod))
app = obj("app","PBXFileReference",explicitFileType="wrapper.application",includeInIndex=0,path="FadedEngine.app",sourceTree="BUILT_PRODUCTS_DIR")
product_group = obj("products","PBXGroup",children=[app],name="Products",sourceTree="<group>")
group = obj("group","PBXGroup",children=files+[product_group],sourceTree="<group>")
target = obj("target","PBXNativeTarget",name="FadedEngine",productName="FadedEngine",productReference=app,
    productType="com.apple.product-type.application",dependencies=[],buildRules=[],packageProductDependencies=products,
    buildPhases=[phase("Sources",sources),phase("Frameworks",link),phase("Resources",resources)],
    buildConfigurationList=config("app-config",dict(
        PRODUCT_BUNDLE_IDENTIFIER="com.kellyvv.phoneclaw",PRODUCT_NAME="FadedEngine",SWIFT_VERSION="5.0",
        TARGETED_DEVICE_FAMILY="1",IPHONEOS_DEPLOYMENT_TARGET="18.0",MARKETING_VERSION="0.1.0",CURRENT_PROJECT_VERSION="1",
        GENERATE_INFOPLIST_FILE="YES",INFOPLIST_KEY_CFBundleDisplayName="FadedAI Test",
        INFOPLIST_KEY_UILaunchScreen_Generation="YES",INFOPLIST_KEY_UIApplicationSceneManifest_Generation="YES",
        INFOPLIST_KEY_UISupportedInterfaceOrientations="UIInterfaceOrientationPortrait",
        ASSETCATALOG_COMPILER_APPICON_NAME="AppIcon",LD_RUNPATH_SEARCH_PATHS=["$(inherited)","@executable_path/Frameworks"],
        CODE_SIGN_ENTITLEMENTS="EngineLab/Engine.entitlements",SUPPORTED_PLATFORMS="iphoneos iphonesimulator")))
root = obj("root","PBXProject",attributes=dict(LastUpgradeCheck="2600"),
    buildConfigurationList=config("proj-config",dict(SDKROOT="iphoneos",IPHONEOS_DEPLOYMENT_TARGET="18.0",
        CLANG_ENABLE_MODULES="YES",SWIFT_VERSION="5.0",SWIFT_OPTIMIZATION_LEVEL="-Onone",DEBUG_INFORMATION_FORMAT="dwarf")),
    compatibilityVersion="Xcode 14.0",developmentRegion="da",hasScannedForEncodings=0,knownRegions=["da","en","Base"],
    mainGroup=group,productRefGroup=product_group,packageReferences=packages,projectDirPath="",projectRoot="",targets=[target])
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
print("EngineLab",len(sources),"Swift files",len(objects),"objects",len(products),"packages")
