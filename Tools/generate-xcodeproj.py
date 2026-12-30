#!/usr/bin/env python3
"""Generate FocusBoard.xcodeproj.

Written as a generator rather than a checked-in blob because a hand-maintained
project.pbxproj is a pile of 24-character hex identifiers that nobody can review
and one dangling reference silently breaks. This script is reviewable, and
re-running it after adding a target is a one-line change.

The targets use PBXFileSystemSynchronizedRootGroup (Xcode 16+), so the project
tracks directories. Adding a Swift file means adding a Swift file.

    python3 Tools/generate-xcodeproj.py

Signing: ad-hoc by default, which needs no account. To use a
certificate, pass CODE_SIGN_IDENTITY to xcodebuild; Tools/make-signing-cert.sh
explains why you want one.
"""

from __future__ import annotations

import hashlib
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PROJECT = ROOT / "FocusBoard.xcodeproj"

DEPLOYMENT_TARGET = "14.0"
SWIFT_VERSION = "5.0"
BUNDLE_PREFIX = "dev.focusboard"

SIGNING_IDENTITY = "-"


def uid(*parts: str) -> str:
    """A stable 24-hex-character object identifier."""
    digest = hashlib.md5("::".join(parts).encode()).hexdigest().upper()
    return digest[:24]


class Project:
    def __init__(self) -> None:
        self.objects: dict[str, str] = {}

    def add(self, key: str, body: str, comment: str = "") -> str:
        label = f"{key} /* {comment} */" if comment else key
        self.objects[label] = body
        return key

    def render(self, root: str, root_comment: str) -> str:
        lines = [
            "// !$*UTF8*$!",
            "{",
            "\tarchiveVersion = 1;",
            "\tclasses = {",
            "\t};",
            "\tobjectVersion = 77;",
            "\tobjects = {",
        ]
        for label in sorted(self.objects):
            lines.append(f"\t\t{label} = {self.objects[label]};")
        lines.append("\t};")
        lines.append(f"\trootObject = {root} /* {root_comment} */;")
        lines.append("}")
        return "\n".join(lines) + "\n"


def quoted(value: str) -> str:
    safe = set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_./$")
    if value and all(c in safe for c in value):
        return value
    escaped = value.replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


def settings_block(settings: dict[str, object], indent: str) -> str:
    lines = []
    for key in sorted(settings):
        value = settings[key]
        if isinstance(value, list):
            lines.append(f"{indent}\t{key} = (")
            for item in value:
                lines.append(f"{indent}\t\t{quoted(str(item))},")
            lines.append(f"{indent}\t);")
        else:
            lines.append(f"{indent}\t{key} = {quoted(str(value))};")
    return "\n".join(lines)


# --------------------------------------------------------------------------
# Build settings
# --------------------------------------------------------------------------

BASE_SETTINGS = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "COPY_PHASE_STRIP": "NO",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "GCC_NO_COMMON_BLOCKS": "YES",
    "MACOSX_DEPLOYMENT_TARGET": DEPLOYMENT_TARGET,
    "SDKROOT": "macosx",
    "SWIFT_VERSION": SWIFT_VERSION,
    "SWIFT_EMIT_LOC_STRINGS": "NO",
    "CODE_SIGN_STYLE": "Manual",
    "CODE_SIGN_IDENTITY": SIGNING_IDENTITY,
    "CODE_SIGNING_REQUIRED": "YES",
    "CODE_SIGNING_ALLOWED": "YES",
    "DEVELOPMENT_TEAM": "",
    "PROVISIONING_PROFILE_SPECIFIER": "",
    "ENABLE_HARDENED_RUNTIME": "NO",
    "ENABLE_APP_SANDBOX": "YES",
    "ENABLE_USER_SCRIPT_SANDBOXING": "NO",
    "DEAD_CODE_STRIPPING": "YES",
    "ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS": "YES",
    "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES",
    "GENERATE_INFOPLIST_FILE": "NO",
}

DEBUG_SETTINGS = {
    "DEBUG_INFORMATION_FORMAT": "dwarf",
    "ENABLE_TESTABILITY": "YES",
    "GCC_OPTIMIZATION_LEVEL": "0",
    "GCC_PREPROCESSOR_DEFINITIONS": ["DEBUG=1", "$(inherited)"],
    "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
    "ONLY_ACTIVE_ARCH": "YES",
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS": ["DEBUG", "$(inherited)"],
    "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
}

RELEASE_SETTINGS = {
    "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
    "ENABLE_NS_ASSERTIONS": "NO",
    "MTL_ENABLE_DEBUG_INFO": "NO",
    "SWIFT_COMPILATION_MODE": "wholemodule",
    "SWIFT_OPTIMIZATION_LEVEL": "-O",
    "VALIDATE_PRODUCT": "YES",
}

KIT_SETTINGS = {
    "PRODUCT_NAME": "FocusBoardKit",
    "PRODUCT_BUNDLE_IDENTIFIER": f"{BUNDLE_PREFIX}.kit",
    "PRODUCT_MODULE_NAME": "FocusBoardKit",
    "DEFINES_MODULE": "YES",
    "DYLIB_COMPATIBILITY_VERSION": "1",
    "DYLIB_CURRENT_VERSION": "1",
    "DYLIB_INSTALL_NAME_BASE": "@rpath",
    "INSTALL_PATH": "$(LOCAL_LIBRARY_DIR)/Frameworks",
    "SKIP_INSTALL": "YES",
    "GENERATE_INFOPLIST_FILE": "YES",
    "INFOPLIST_KEY_NSHumanReadableCopyright": "",
    "CURRENT_PROJECT_VERSION": "4",
    "MARKETING_VERSION": "0.1",
    "VERSIONING_SYSTEM": "apple-generic",
    "LD_RUNPATH_SEARCH_PATHS": [
        "$(inherited)",
        "@executable_path/../Frameworks",
        "@loader_path/Frameworks",
    ],
    "SWIFT_INSTALL_OBJC_HEADER": "NO",
}

VIEWS_SETTINGS = dict(KIT_SETTINGS)
VIEWS_SETTINGS.update({
    "PRODUCT_NAME": "FocusBoardViews",
    "PRODUCT_BUNDLE_IDENTIFIER": f"{BUNDLE_PREFIX}.views",
    "PRODUCT_MODULE_NAME": "FocusBoardViews",
})

APP_SETTINGS = {
    "PRODUCT_NAME": "FocusBoard",
    "PRODUCT_BUNDLE_IDENTIFIER": f"{BUNDLE_PREFIX}.app",
    "PRODUCT_MODULE_NAME": "FocusBoardApp",
    "INFOPLIST_FILE": "FocusBoardApp/Info.plist",
    "CODE_SIGN_ENTITLEMENTS": "FocusBoardApp/FocusBoardApp.entitlements",
    "CURRENT_PROJECT_VERSION": "4",
    "MARKETING_VERSION": "0.1",
    "COMBINE_HIDPI_IMAGES": "YES",
    "ENABLE_PREVIEWS": "YES",
    "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/../Frameworks"],
}



# --------------------------------------------------------------------------

def main() -> int:
    p = Project()

    # ---- Products -------------------------------------------------------
    products = {
        "kit": ("FocusBoardKit.framework", "wrapper.framework"),
        "views": ("FocusBoardViews.framework", "wrapper.framework"),
        "app": ("FocusBoard.app", "wrapper.application"),
    }
    product_refs = {}
    for key, (name, filetype) in products.items():
        ref = uid("product", key)
        p.add(ref, "{isa = PBXFileReference; explicitFileType = %s; "
                   "includeInIndex = 0; path = %s; sourceTree = BUILT_PRODUCTS_DIR; }"
              % (filetype, quoted(name)), name)
        product_refs[key] = (ref, name)

    products_group = uid("group", "Products")
    p.add(products_group,
          "{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n"
          + "".join(f"\t\t\t\t{product_refs[k][0]} /* {product_refs[k][1]} */,\n"
                    for k in ["kit", "views", "app"])
          + "\t\t\t);\n\t\t\tname = Products;\n\t\t\tsourceTree = \"<group>\";\n\t\t}",
          "Products")

    # ---- Synchronised source directories --------------------------------
    # One per target, each tracking the directory layout.
    target_ids = {
        "kit": uid("target", "FocusBoardKit"),
        "views": uid("target", "FocusBoardViews"),
        "app": uid("target", "FocusBoardApp"),
    }

    def sync_group(key: str, path: str, exceptions: list[str]) -> str:
        children = ""
        if exceptions:
            exc_id = uid("exception", key)
            p.add(exc_id,
                  "{\n\t\t\tisa = PBXFileSystemSynchronizedBuildFileExceptionSet;\n"
                  "\t\t\tmembershipExceptions = (\n"
                  + "".join(f"\t\t\t\t{quoted(e)},\n" for e in exceptions)
                  + "\t\t\t);\n"
                  f"\t\t\ttarget = {target_ids[key]} /* {path} */;\n\t\t}}",
                  "Exceptions for " + path)
            children = ("\t\t\texceptions = (\n"
                        f"\t\t\t\t{exc_id} /* Exceptions for {path} */,\n"
                        "\t\t\t);\n")
        gid = uid("syncgroup", path)
        p.add(gid,
              "{\n\t\t\tisa = PBXFileSystemSynchronizedRootGroup;\n"
              + children
              + f"\t\t\tpath = {quoted(path)};\n"
              "\t\t\tsourceTree = \"<group>\";\n\t\t}",
              path)
        return gid

    groups = {
        "kit": sync_group("kit", "FocusBoardKit", []),
        "views": sync_group("views", "FocusBoardViews", []),
        # Info.plist is consumed by INFOPLIST_FILE, not copied as a resource.
        "app": sync_group("app", "FocusBoardApp",
                          ["Info.plist", "FocusBoardApp.entitlements"]),
    }

    main_group = uid("group", "main")
    p.add(main_group,
          "{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n"
          + "".join(f"\t\t\t\t{groups[k]} /* {name} */,\n" for k, name in [
              ("kit", "FocusBoardKit"),
              ("views", "FocusBoardViews"),
              ("app", "FocusBoardApp"),
          ])
          + f"\t\t\t\t{products_group} /* Products */,\n"
          + "\t\t\t);\n\t\t\tsourceTree = \"<group>\";\n\t\t}",
          "main")

    # ---- Build files for linking and embedding ---------------------------
    def build_file(key: str, ref: str, name: str, attributes: list[str] | None = None) -> str:
        bid = uid("buildfile", key)
        settings = ""
        if attributes:
            settings = ("\n\t\t\tsettings = {ATTRIBUTES = ("
                        + ", ".join(attributes) + "); };")
        p.add(bid,
              "{isa = PBXBuildFile; fileRef = %s /* %s */;%s }" % (ref, name, settings),
              f"{name} in {key}")
        return bid

    kit_ref, kit_name = product_refs["kit"]
    views_ref, views_name = product_refs["views"]

    link_kit_views = build_file("link-kit-views", kit_ref, kit_name)
    link_kit_app = build_file("link-kit-app", kit_ref, kit_name)
    link_views_app = build_file("link-views-app", views_ref, views_name)

    embed_kit = build_file("embed-kit", kit_ref, kit_name,
                           ["CodeSignOnCopy", "RemoveHeadersOnCopy"])
    embed_views = build_file("embed-views", views_ref, views_name,
                             ["CodeSignOnCopy", "RemoveHeadersOnCopy"])

    # ---- Build phases ----------------------------------------------------
    def phase(key: str, isa: str, files: list[str], extra: dict[str, object] | None = None,
              comment: str = "") -> str:
        pid = uid("phase", key)
        body = ["{", "\t\t\tisa = %s;" % isa, "\t\t\tbuildActionMask = 2147483647;",
                "\t\t\tfiles = ("]
        for f in files:
            body.append(f"\t\t\t\t{f},")
        body.append("\t\t\t);")
        if extra:
            body.append(settings_block(extra, "\t\t"))
        body.append("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
        body.append("\t\t}")
        p.add(pid, "\n".join(body), comment or key)
        return pid

    phases = {}
    for key in ["kit", "views", "app"]:
        phases[(key, "sources")] = phase(f"{key}-sources", "PBXSourcesBuildPhase", [],
                                         comment=f"Sources ({key})")
        phases[(key, "resources")] = phase(f"{key}-resources", "PBXResourcesBuildPhase", [],
                                           comment=f"Resources ({key})")

    phases[("kit", "frameworks")] = phase("kit-frameworks", "PBXFrameworksBuildPhase", [],
                                          comment="Frameworks (kit)")
    phases[("views", "frameworks")] = phase("views-frameworks", "PBXFrameworksBuildPhase",
                                            [link_kit_views], comment="Frameworks (views)")
    phases[("app", "frameworks")] = phase("app-frameworks", "PBXFrameworksBuildPhase",
                                          [link_kit_app, link_views_app], comment="Frameworks (app)")

    phases[("app", "embed-frameworks")] = phase(
        "app-embed-frameworks", "PBXCopyFilesBuildPhase", [embed_kit, embed_views],
        {"dstPath": "", "dstSubfolderSpec": 10, "name": "Embed Frameworks"},
        comment="Embed Frameworks")

    # ---- Configurations --------------------------------------------------
    def config_list(key: str, settings: dict[str, object], base: bool = False) -> str:
        ids = []
        for name, overlay in [("Debug", DEBUG_SETTINGS), ("Release", RELEASE_SETTINGS)]:
            merged: dict[str, object] = {}
            if base:
                merged.update(BASE_SETTINGS)
                merged.update(overlay)
            merged.update(settings)
            cid = uid("config", key, name)
            p.add(cid,
                  "{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {\n"
                  + settings_block(merged, "\t\t\t")
                  + f"\n\t\t\t}};\n\t\t\tname = {name};\n\t\t}}",
                  name)
            ids.append((cid, name))
        lid = uid("configlist", key)
        p.add(lid,
              "{\n\t\t\tisa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n"
              + "".join(f"\t\t\t\t{cid} /* {name} */,\n" for cid, name in ids)
              + "\t\t\t);\n\t\t\tdefaultConfigurationIsVisible = 0;\n"
                "\t\t\tdefaultConfigurationName = Release;\n\t\t}",
              f"Build configuration list for {key}")
        return lid

    project_configs = config_list("project", {}, base=True)
    target_configs = {
        "kit": config_list("kit", KIT_SETTINGS),
        "views": config_list("views", VIEWS_SETTINGS),
        "app": config_list("app", APP_SETTINGS),
    }

    project_id = uid("project", "FocusBoard")

    # ---- Dependencies ----------------------------------------------------
    def dependency(key: str, on: str, name: str) -> str:
        proxy = uid("proxy", key, on)
        p.add(proxy,
              "{\n\t\t\tisa = PBXContainerItemProxy;\n"
              f"\t\t\tcontainerPortal = {project_id} /* Project object */;\n"
              "\t\t\tproxyType = 1;\n"
              f"\t\t\tremoteGlobalIDString = {target_ids[on]};\n"
              f"\t\t\tremoteInfo = {quoted(name)};\n\t\t}}",
              f"PBXContainerItemProxy {key}->{on}")
        did = uid("dependency", key, on)
        p.add(did,
              "{\n\t\t\tisa = PBXTargetDependency;\n"
              f"\t\t\ttarget = {target_ids[on]} /* {name} */;\n"
              f"\t\t\ttargetProxy = {proxy} /* PBXContainerItemProxy */;\n\t\t}}",
              f"PBXTargetDependency {key}->{on}")
        return did

    deps = {
        "kit": [],
        "views": [dependency("views", "kit", "FocusBoardKit")],
        "app": [dependency("app", "kit", "FocusBoardKit"),
                dependency("app", "views", "FocusBoardViews")],
    }

    # ---- Targets ---------------------------------------------------------
    target_specs = {
        "kit": ("FocusBoardKit", "com.apple.product-type.framework",
                ["sources", "frameworks", "resources"]),
        "views": ("FocusBoardViews", "com.apple.product-type.framework",
                  ["sources", "frameworks", "resources"]),
        "app": ("FocusBoard", "com.apple.product-type.application",
                ["sources", "frameworks", "resources",
                 "embed-frameworks"]),
    }

    for key, (name, product_type, phase_keys) in target_specs.items():
        ref, product_name = product_refs[key]
        body = ["{", "\t\t\tisa = PBXNativeTarget;",
                f"\t\t\tbuildConfigurationList = {target_configs[key]} /* Build configuration list */;",
                "\t\t\tbuildPhases = ("]
        for pk in phase_keys:
            body.append(f"\t\t\t\t{phases[(key, pk)]} /* {pk} */,")
        body.append("\t\t\t);")
        body.append("\t\t\tbuildRules = (")
        body.append("\t\t\t);")
        body.append("\t\t\tdependencies = (")
        for d in deps[key]:
            body.append(f"\t\t\t\t{d} /* PBXTargetDependency */,")
        body.append("\t\t\t);")
        body.append("\t\t\tfileSystemSynchronizedGroups = (")
        body.append(f"\t\t\t\t{groups[key]},")
        body.append("\t\t\t);")
        body.append(f"\t\t\tname = {quoted(name)};")
        body.append(f"\t\t\tproductName = {quoted(name)};")
        body.append(f"\t\t\tproductReference = {ref} /* {product_name} */;")
        body.append(f"\t\t\tproductType = {product_type};")
        body.append("\t\t}")
        p.add(target_ids[key], "\n".join(body), name)

    # ---- Project ---------------------------------------------------------
    target_attributes = "".join(
        f"\t\t\t\t\t{target_ids[k]} = {{\n"
        "\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;\n"
        "\t\t\t\t\t};\n"
        for k in ["kit", "views", "app"]
    )
    p.add(project_id,
          "{\n\t\t\tisa = PBXProject;\n"
          "\t\t\tattributes = {\n"
          "\t\t\t\tBuildIndependentTargetsInParallel = 1;\n"
          "\t\t\t\tLastSwiftUpdateCheck = 1600;\n"
          "\t\t\t\tLastUpgradeCheck = 1600;\n"
          "\t\t\t\tTargetAttributes = {\n" + target_attributes + "\t\t\t\t};\n"
          "\t\t\t};\n"
          f"\t\t\tbuildConfigurationList = {project_configs} /* Build configuration list */;\n"
          "\t\t\tdevelopmentRegion = en;\n"
          "\t\t\thasScannedForEncodings = 0;\n"
          "\t\t\tknownRegions = (\n\t\t\t\ten,\n\t\t\t\tBase,\n\t\t\t);\n"
          f"\t\t\tmainGroup = {main_group};\n"
          "\t\t\tminimizedProjectReferenceProxies = 1;\n"
          "\t\t\tpreferredProjectObjectVersion = 77;\n"
          f"\t\t\tproductRefGroup = {products_group} /* Products */;\n"
          "\t\t\tprojectDirPath = \"\";\n"
          "\t\t\tprojectRoot = \"\";\n"
          "\t\t\ttargets = (\n"
          + "".join(f"\t\t\t\t{target_ids[k]} /* {target_specs[k][0]} */,\n"
                    for k in ["kit", "views", "app"])
          + "\t\t\t);\n\t\t}",
          "Project object")

    PROJECT.mkdir(parents=True, exist_ok=True)
    (PROJECT / "project.pbxproj").write_text(p.render(project_id, "Project object"))

    schemes = PROJECT / "xcshareddata" / "xcschemes"
    schemes.mkdir(parents=True, exist_ok=True)
    (schemes / "FocusBoard.xcscheme").write_text(scheme(target_ids["app"]))

    print(f"wrote {PROJECT.relative_to(ROOT)}/project.pbxproj "
          f"({len(p.objects)} objects, 3 targets)")
    return 0


def scheme(app_target: str) -> str:
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1600" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES"
            buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            <BuildableReference BuildableIdentifier = "primary"
               BlueprintIdentifier = "{app_target}"
               BuildableName = "FocusBoard.app" BlueprintName = "FocusBoard"
               ReferencedContainer = "container:FocusBoard.xcodeproj" />
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0"
      useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target}"
            BuildableName = "FocusBoard.app" BlueprintName = "FocusBoard"
            ReferencedContainer = "container:FocusBoard.xcodeproj" />
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target}"
            BuildableName = "FocusBoard.app" BlueprintName = "FocusBoard"
            ReferencedContainer = "container:FocusBoard.xcodeproj" />
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction buildConfiguration = "Debug" />
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES" />
</Scheme>
"""


if __name__ == "__main__":
    sys.exit(main())
