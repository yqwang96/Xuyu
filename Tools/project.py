#!/usr/bin/env python3
"""Generate a self-contained, editable Xcode project without package downloads."""
import json, plistlib, uuid
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
project = ROOT/'Xuyu.xcodeproj'
project.mkdir(exist_ok=True)
def put(name,obj):
    path=ROOT/name
    path.parent.mkdir(exist_ok=True,parents=True)
    path.write_bytes(plistlib.dumps(obj,sort_keys=False))
def asset(path,images=None):
    data={'info':{'author':'xcode','version':1}}
    if images is not None: data['images']=images
    (ROOT/path/'Contents.json').write_text(json.dumps(data,indent=2)+'\n')
asset('Assets/Assets.xcassets')
asset('Assets/Assets.xcassets/AppIcon.appiconset',[{'idiom':'universal','platform':'ios','size':'1024x1024','filename':'Xuyu.png'}])

common=dict(CFBundleDevelopmentRegion='zh-Hans',CFBundleExecutable='$(EXECUTABLE_NAME)',
            CFBundleIdentifier='$(PRODUCT_BUNDLE_IDENTIFIER)',CFBundleInfoDictionaryVersion='6.0',
            CFBundleName='$(PRODUCT_NAME)',CFBundleShortVersionString='$(MARKETING_VERSION)',
            CFBundleVersion='$(CURRENT_PROJECT_VERSION)')
put('Config/Phone-Info.plist',dict(common,CFBundleDisplayName='须臾',CFBundlePackageType='APPL',LSRequiresIPhoneOS=True,
    UIApplicationSceneManifest={'UIApplicationSupportsMultipleScenes':False},UILaunchScreen={},
    NSBonjourServices=['_xuyu-time._tcp'],
    NSLocalNetworkUsageDescription='启用附近同步后，在局域网内发现自己的 Mac 并直接交换时间记录。',
    NSCameraUsageDescription='仅在你点扫描配对码时，用相机读取个人 Mac 上显示的须臾配对码。',
    CFBundleURLTypes=[dict(CFBundleURLName='com.bephdwyq.xuyu.activity',CFBundleURLSchemes=['xuyu'])],
    UISupportedInterfaceOrientations=['UIInterfaceOrientationPortrait','UIInterfaceOrientationLandscapeLeft','UIInterfaceOrientationLandscapeRight'],
    NSLocationWhenInUseUsageDescription='你点「设为当前位置」时，用一次定位保存家或公司的位置。坐标仅保存在本机。',
    NSLocationAlwaysAndWhenInUseUsageDescription='开启后，在离开或到达家和公司时生成待确认的通勤建议。不会保存沿途轨迹，也不会自动改动你的时间线。'))
put('Config/Widget-Info.plist',dict(common,CFBundleDisplayName='须臾快捷切换',CFBundlePackageType='XPC!',
    NSExtension={'NSExtensionPointIdentifier':'com.apple.widgetkit-extension'}))
put('Config/PrivacyInfo.xcprivacy',{'NSPrivacyTracking':False,'NSPrivacyTrackingDomains':[],'NSPrivacyCollectedDataTypes':[],
            'NSPrivacyAccessedAPITypes':[{'NSPrivacyAccessedAPIType':'NSPrivacyAccessedAPICategoryUserDefaults',
                                            'NSPrivacyAccessedAPITypeReasons':['CA92.1']}]})
obj={}
def key(name):
    return uuid.uuid5(uuid.NAMESPACE_URL,'xuyu://'+name).hex[:24].upper()
def new(identifier,cls,**fields):
    uid=key(identifier); obj[uid]=dict(isa=cls,**fields); return uid
def file(path,kind='sourcecode.swift'):
    return new('file '+path,'PBXFileReference',lastKnownFileType=kind,path=path,sourceTree='<group>')
def group(name,children):
    return new('group '+name,'PBXGroup',children=children,name=name,sourceTree='<group>')
def phase(identifier,kind,items,**kw):
    refs=[new('build '+identifier+k,'PBXBuildFile',fileRef=k) for k in items]
    return new('phase '+identifier,kind,buildActionMask=2147483647,files=refs,runOnlyForDeploymentPostprocessing=0,**kw)
def settings(name,shared,debug=None,release=None,config=None):
    configs=[]
    for env,extra in [('Debug',debug),('Release',release)]:
        cfg=new(name+env,'XCBuildConfiguration',name=env,buildSettings=dict(shared,**(extra or {})))
        if config: obj[cfg]['baseConfigurationReference']=config
        configs.append(cfg)
    return new(name+' profiles','XCConfigurationList',buildConfigurations=configs,defaultConfigurationIsVisible=0,defaultConfigurationName='Release')

src = {}
for directory in ['TimeCore','SharedUI','iOS','Widget']:
    src[directory]=[file(str(path.relative_to(ROOT))) for path in sorted((ROOT/'Sources'/directory).glob('*.swift'))]
icons=file('Assets/Assets.xcassets','folder.assetcatalog')
license_file=file('LICENSE','text')
privacy=file('Config/PrivacyInfo.xcprivacy','text.xml')
xcconfig=file('Config/Signing.xcconfig','text.xcconfig')
mainBin=new('phone bin','PBXFileReference',explicitFileType='wrapper.application',includeInIndex=0,path='Xuyu.app',sourceTree='BUILT_PRODUCTS_DIR')
widgetBin=new('extension bin','PBXFileReference',explicitFileType='wrapper.app-extension',includeInIndex=0,path='XuyuQuick.appex',sourceTree='BUILT_PRODUCTS_DIR')
testsBin=new('ui tests bin','PBXFileReference',explicitFileType='wrapper.cfbundle',includeInIndex=0,path='XuyuUITests.xctest',sourceTree='BUILT_PRODUCTS_DIR')
testsFiles=[file(str(path.relative_to(ROOT))) for path in sorted((ROOT/'Tests/XuyuUITests').glob('*.swift'))]
products=group('Products',[mainBin,widgetBin,testsBin])
root=group('须臾',[group(name,items) for name,items in src.items()]+[
    group('Config',[icons,file('Config/Phone-Info.plist','text.plist.xml'),file('Config/Widget-Info.plist','text.plist.xml'),privacy,xcconfig]),
    group('XuyuUITests',testsFiles),license_file,products])
projectSettings=settings('Project',dict(CLANG_ENABLE_MODULES='YES',SDKROOT='iphoneos',IPHONEOS_DEPLOYMENT_TARGET='17.0',
    SWIFT_VERSION='5.0',SWIFT_STRICT_CONCURRENCY='targeted',CODE_SIGN_STYLE='Automatic',CURRENT_PROJECT_VERSION='8',
    MARKETING_VERSION='1.2.5',TARGETED_DEVICE_FAMILY='1',SUPPORTED_PLATFORMS='iphoneos iphonesimulator',
    SUPPORTS_MACCATALYST='NO',ENABLE_USER_SCRIPT_SANDBOXING='YES',LOCALIZATION_PREFERS_STRING_CATALOGS='YES'),
    dict(SWIFT_OPTIMIZATION_LEVEL='-Onone',SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG $(inherited)',ONLY_ACTIVE_ARCH='YES',
         ENABLE_TESTABILITY='YES',DEBUG_INFORMATION_FORMAT='dwarf'),
    dict(SWIFT_COMPILATION_MODE='wholemodule',SWIFT_OPTIMIZATION_LEVEL='-O',DEBUG_INFORMATION_FORMAT='dwarf-with-dsym'),
    config=xcconfig)
widgetSettings=settings('Widget',dict(PRODUCT_NAME='XuyuQuick',PRODUCT_BUNDLE_IDENTIFIER='$(XUYU_BUNDLE).quick',
    GENERATE_INFOPLIST_FILE='NO',INFOPLIST_FILE='Config/Widget-Info.plist',APPLICATION_EXTENSION_API_ONLY='YES',SKIP_INSTALL='YES',
    LD_RUNPATH_SEARCH_PATHS=['$(inherited)','@executable_path/Frameworks','@executable_path/../../Frameworks']))
phoneSettings=settings('Xuyu',dict(PRODUCT_NAME='Xuyu',PRODUCT_BUNDLE_IDENTIFIER='$(XUYU_BUNDLE)',GENERATE_INFOPLIST_FILE='NO',
    INFOPLIST_FILE='Config/Phone-Info.plist',ASSETCATALOG_COMPILER_APPICON_NAME='AppIcon',
    LD_RUNPATH_SEARCH_PATHS=['$(inherited)','@executable_path/Frameworks']))
widget=new('extension','PBXNativeTarget',buildConfigurationList=widgetSettings,buildPhases=[
    phase('widget sources','PBXSourcesBuildPhase',src['Widget']),phase('widget frameworks','PBXFrameworksBuildPhase',[]),
    phase('widget resources','PBXResourcesBuildPhase',[license_file])],buildRules=[],dependencies=[],name='XuyuQuick',productName='XuyuQuick',
    productReference=widgetBin,productType='com.apple.product-type.app-extension')
proxy=new('widget proxy','PBXContainerItemProxy',containerPortal=key('project'),proxyType=1,remoteGlobalIDString=widget,remoteInfo='XuyuQuick')
dependency=new('widget dependency','PBXTargetDependency',target=widget,targetProxy=proxy)
embed=phase('embed','PBXCopyFilesBuildPhase',[widgetBin],dstPath='',dstSubfolderSpec=13,name='Embed App Extensions')
obj[obj[embed]['files'][0]]['settings']={'ATTRIBUTES':['RemoveHeadersOnCopy']}
phone=new('phone','PBXNativeTarget',buildConfigurationList=phoneSettings,buildPhases=[
    phase('sources','PBXSourcesBuildPhase',src['TimeCore']+src['SharedUI']+src['iOS']),
    phase('frameworks','PBXFrameworksBuildPhase',[]),phase('resources','PBXResourcesBuildPhase',[icons,privacy,license_file]),embed],
    buildRules=[],dependencies=[dependency],name='Xuyu',productName='Xuyu',productReference=mainBin,
    productType='com.apple.product-type.application')
testsConfig=settings('UITests',dict(PRODUCT_NAME='XuyuUITests',PRODUCT_BUNDLE_IDENTIFIER='$(XUYU_BUNDLE).uitests',
    SUPPORTED_PLATFORMS='iphonesimulator',GENERATE_INFOPLIST_FILE='YES',TEST_TARGET_NAME='Xuyu',SKIP_INSTALL='YES',
    LD_RUNPATH_SEARCH_PATHS=['$(inherited)','@executable_path/Frameworks','@loader_path/Frameworks']))
appProxy=new('app proxy','PBXContainerItemProxy',containerPortal=key('project'),proxyType=1,remoteGlobalIDString=phone,remoteInfo='Xuyu')
appDependency=new('app dependency','PBXTargetDependency',target=phone,targetProxy=appProxy)
uiTests=new('tests','PBXNativeTarget',buildConfigurationList=testsConfig,buildPhases=[
    phase('test sources','PBXSourcesBuildPhase',testsFiles),phase('test frameworks','PBXFrameworksBuildPhase',[]),
    phase('test resources','PBXResourcesBuildPhase',[])],buildRules=[],dependencies=[appDependency],name='XuyuUITests',
    productName='XuyuUITests',productReference=testsBin,productType='com.apple.product-type.bundle.ui-testing')
p=new('project','PBXProject',attributes=dict(BuildIndependentTargetsInParallel='YES',LastSwiftUpdateCheck='1600',
    TargetAttributes={k:dict(CreatedOnToolsVersion='16.0',ProvisioningStyle='Automatic') for k in [phone,widget]}),
    buildConfigurationList=projectSettings,compatibilityVersion='Xcode 14.0',developmentRegion='zh-Hans',hasScannedForEncodings=0,
    knownRegions=['zh-Hans','en','Base'],mainGroup=root,productRefGroup=products,projectDirPath='',projectRoot='',targets=[phone,widget,uiTests])
obj[p]['attributes']['TargetAttributes'][uiTests]=dict(CreatedOnToolsVersion='16.0',TestTargetID=phone)
# Standard property-list serialization, also parseable without an Xcode installation.
put('Xuyu.xcodeproj/project.pbxproj',dict(archiveVersion='1',classes={},objectVersion='56',objects=obj,rootObject=p))
scheme=project/'xcshareddata/xcschemes/Xuyu.xcscheme'
scheme.parent.mkdir(exist_ok=True,parents=True)
ref=f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{phone}" BuildableName="Xuyu.app" BlueprintName="Xuyu" ReferencedContainer="container:Xuyu.xcodeproj"/>'
testref=f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{uiTests}" BuildableName="XuyuUITests.xctest" BlueprintName="XuyuUITests" ReferencedContainer="container:Xuyu.xcodeproj"/>'
scheme.write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.7">
 <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
  <BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{ref}</BuildActionEntry></BuildActionEntries>
 </BuildAction>
 <TestAction buildConfiguration="Debug" shouldUseLaunchSchemeArgsEnv="YES">
  <Testables><TestableReference skipped="NO" parallelizable="NO">{testref}</TestableReference></Testables>
 </TestAction>
 <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES">
  <BuildableProductRunnable runnableDebuggingMode="0">{ref}</BuildableProductRunnable>
 </LaunchAction>
 <ProfileAction buildConfiguration="Release"><BuildableProductRunnable runnableDebuggingMode="0">{ref}</BuildableProductRunnable></ProfileAction>
 <AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')
