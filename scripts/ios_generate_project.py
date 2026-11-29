#!/usr/bin/env python3
"""Generate the small native project without an additional build-system dependency."""
from pathlib import Path
import hashlib,json
root=Path(__file__).resolve().parents[1]/'ios'; project=root/'Xvid.xcodeproj';project.mkdir(exist_ok=True)
objects={}
def uid(s):return hashlib.sha256(s.encode()).hexdigest()[:24].upper()
def add(key,isa,**fields):i=uid(key);objects[i]={'isa':isa,**fields};return i
def ref(path,typ=None):return add('file:'+path,'PBXFileReference',path=path,sourceTree='<group>',**({'lastKnownFileType':typ} if typ else {}))
configRef=ref('Configuration.xcconfig','text.xcconfig');core=ref('build/XvidCore.xcframework','wrapper.xcframework')
shared=[ref('Shared/'+p.name,'sourcecode.swift') for p in sorted((root/'Shared').glob('*.swift'))]
app=[ref('App/XvidApp.swift','sourcecode.swift')];ext=[ref('Share/ShareViewController.swift','sourcecode.swift')]
tests=[ref('Tests/ResolverTests.swift','sourcecode.swift')]
ui=[ref('UITests/FlowUITests.swift','sourcecode.swift')]
resources=[ref('Tests/'+p.name,'text.json' if p.suffix=='.json' else 'file') for p in sorted((root/'Tests').glob('fixture*'))]
products=[];targets=[]
for name,files,productType,extension,settings in [('Xvid',shared+app,'com.apple.product-type.application','app',{'INFOPLIST_FILE':'App/Info.plist','CODE_SIGN_ENTITLEMENTS':'App/App.entitlements','PRODUCT_BUNDLE_IDENTIFIER':'$(XVID_BUNDLE_PREFIX)','ASSETCATALOG_COMPILER_APPICON_NAME':'AppIcon'}),('XvidShare',shared+ext,'com.apple.product-type.app-extension','appex',{'INFOPLIST_FILE':'Share/Info.plist','CODE_SIGN_ENTITLEMENTS':'Share/Share.entitlements','PRODUCT_BUNDLE_IDENTIFIER':'$(XVID_BUNDLE_PREFIX).share','APPLICATION_EXTENSION_API_ONLY':'YES','SKIP_INSTALL':'YES'}),('XvidTests',tests,'com.apple.product-type.bundle.unit-test','xctest',{'GENERATE_INFOPLIST_FILE':'YES','PRODUCT_BUNDLE_IDENTIFIER':'$(XVID_BUNDLE_PREFIX).tests','TEST_HOST':'$(BUILT_PRODUCTS_DIR)/Xvid.app/Xvid','BUNDLE_LOADER':'$(TEST_HOST)'}),('XvidUITests',ui,'com.apple.product-type.bundle.ui-testing','xctest',{'GENERATE_INFOPLIST_FILE':'YES','PRODUCT_BUNDLE_IDENTIFIER':'$(XVID_BUNDLE_PREFIX).uitests','TEST_TARGET_NAME':'Xvid'})]:
 product=add('product:'+name,'PBXFileReference',explicitFileType={'app':'wrapper.application','appex':'wrapper.app-extension','xctest':'wrapper.cfbundle'}[extension],path=name+'.'+extension,sourceTree='BUILT_PRODUCTS_DIR');products.append(product)
 configs=[]
 for mode in ['Debug','Release']:
  configs.append(add(name+mode,'XCBuildConfiguration',baseConfigurationReference=configRef,name=mode,buildSettings={'PRODUCT_NAME':'$(TARGET_NAME)','SDKROOT':'iphoneos','SUPPORTED_PLATFORMS':'iphoneos iphonesimulator','SWIFT_OPTIMIZATION_LEVEL':'-Onone' if mode=='Debug' else '-O','ENABLE_TESTABILITY':'YES' if mode=='Debug' else 'NO','SWIFT_ACTIVE_COMPILATION_CONDITIONS':'DEBUG' if mode=='Debug' else '',**settings}))
 config=add(name+'configs','XCConfigurationList',buildConfigurations=configs,defaultConfigurationIsVisible=0,defaultConfigurationName='Release')
 sources=add(name+'sources','PBXSourcesBuildPhase',buildActionMask=2147483647,files=[add(name+f,'PBXBuildFile',fileRef=f) for f in files],runOnlyForDeploymentPostprocessing=0)
 frameworks=add(name+'frameworks','PBXFrameworksBuildPhase',buildActionMask=2147483647,files=[add(name+'core','PBXBuildFile',fileRef=core)],runOnlyForDeploymentPostprocessing=0)
 resourceRefs=resources if name=='XvidTests' else ([ref('App/Assets.xcassets','folder.assetcatalog')] if name=='Xvid' else [])
 res=add(name+'resources','PBXResourcesBuildPhase',buildActionMask=2147483647,files=[add(name+'res'+f,'PBXBuildFile',fileRef=f) for f in resourceRefs],runOnlyForDeploymentPostprocessing=0)
 targets.append(add(name,'PBXNativeTarget',name=name,productName=name,productType=productType,productReference=product,buildConfigurationList=config,buildPhases=[sources,frameworks,res],buildRules=[],dependencies=[]))
proxy=add('shareproxy','PBXContainerItemProxy',containerPortal=uid('project'),proxyType=1,remoteGlobalIDString=targets[1],remoteInfo='XvidShare')
dep=add('sharedep','PBXTargetDependency',target=targets[1],targetProxy=proxy)
embed=add('embedshare','PBXCopyFilesBuildPhase',buildActionMask=2147483647,dstPath='',dstSubfolderSpec=13,files=[add('shareembedfile','PBXBuildFile',fileRef=products[1],settings={'ATTRIBUTES':['RemoveHeadersOnCopy']})],name='Embed App Extensions',runOnlyForDeploymentPostprocessing=0)
objects[targets[0]]['buildPhases'].append(embed);objects[targets[0]]['dependencies'].append(dep)
proxy=add('testproxy','PBXContainerItemProxy',containerPortal=uid('project'),proxyType=1,remoteGlobalIDString=targets[0],remoteInfo='Xvid')
objects[targets[2]]['dependencies'].append(add('testdep','PBXTargetDependency',target=targets[0],targetProxy=proxy))
prodGroup=add('products','PBXGroup',name='Products',children=products,sourceTree='<group>')
files=[key for key,val in objects.items() if val['isa']=='PBXFileReference' and key not in products]
main=add('main','PBXGroup',children=files+[prodGroup],sourceTree='<group>')
confs=[add('project'+mode,'XCBuildConfiguration',name=mode,buildSettings={'CLANG_ENABLE_MODULES':'YES','ENABLE_USER_SCRIPT_SANDBOXING':'YES'}) for mode in ['Debug','Release']]
conf=add('projectconfigs','XCConfigurationList',buildConfigurations=confs,defaultConfigurationIsVisible=0,defaultConfigurationName='Release')
p=add('project','PBXProject',attributes={'LastUpgradeCheck':'2700','BuildIndependentTargetsInParallel':'YES'},buildConfigurationList=conf,compatibilityVersion='Xcode 14.0',developmentRegion='en',hasScannedForEncodings=0,knownRegions=['en','Base'],mainGroup=main,productRefGroup=prodGroup,projectDirPath='',projectRoot='',targets=targets)
def fmt(v):
 if isinstance(v,dict):return '{ '+ ' '.join(json.dumps(k)+' = '+fmt(x)+';' for k,x in v.items())+' }'
 if isinstance(v,list):return '('+','.join(fmt(x) for x in v)+(',' if v else '')+')'
 if isinstance(v,int):return str(v)
 return json.dumps(v)
(project/'project.pbxproj').write_text('// !$*UTF8*$!\n'+fmt({'archiveVersion':1,'classes':{},'objectVersion':56,'objects':objects,'rootObject':p})+'\n')
schemes=project/'xcshareddata'/'xcschemes';schemes.mkdir(parents=True,exist_ok=True)
def buildref(i,name):return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{targets[i]}" BuildableName="{name}" BlueprintName="{["Xvid","XvidShare","XvidTests","XvidUITests"][i]}" ReferencedContainer="container:Xvid.xcodeproj"/>'
(schemes/'Xvid.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?><Scheme LastUpgradeVersion="2700" version="1.3"><BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{buildref(0,'Xvid.app')}</BuildActionEntry></BuildActionEntries></BuildAction><TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO">{buildref(2,'XvidTests.xctest')}</TestableReference><TestableReference skipped="NO">{buildref(3,'XvidUITests.xctest')}</TestableReference></Testables></TestAction><LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{buildref(0,'Xvid.app')}</BuildableProductRunnable></LaunchAction><ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{buildref(0,'Xvid.app')}</BuildableProductRunnable></ProfileAction><AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/></Scheme>''')
print('Generated ios/Xvid.xcodeproj')
