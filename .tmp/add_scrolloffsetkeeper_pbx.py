import re
import uuid

path = "HAoMusic.xcodeproj/project.pbxproj"
with open(path) as f:
    text = f.read()

def new_id():
    return uuid.uuid4().hex[:24].upper()

file_ref = new_id()
build_file = new_id()
print("fileRef:", file_ref)
print("buildFile:", build_file)

# 1. PBXFileReference (insert after Navigation.swift's file ref line)
nav_ref = "\t\t52C8BB1B89D7923FDD899D37 = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = Navigation.swift; sourceTree = \"<group>\"; };\n"
assert nav_ref in text, "Navigation file ref not found"
new_ref = "\t\t%s = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = ScrollOffsetKeeper.swift; sourceTree = \"<group>\"; };\n" % file_ref
text = text.replace(nav_ref, nav_ref + new_ref, 1)

# 2. PBXBuildFile (insert after Navigation.swift's build file line)
nav_bf = "\t\t8E643A67EFE2E5412A58B2DC = {isa = PBXBuildFile; fileRef = 52C8BB1B89D7923FDD899D37; };\n"
assert nav_bf in text, "Navigation build file not found"
new_bf = "\t\t%s = {isa = PBXBuildFile; fileRef = %s; };\n" % (build_file, file_ref)
text = text.replace(nav_bf, nav_bf + new_bf, 1)

# 3. Add fileRef to the Shared group (7C5C6239D18BC4D11074C4E5) children,
# right after the last child ED8C0BDCADAB49BE919BD98F.
shared_anchor = "\t\t\t\tED8C0BDCADAB49BE919BD98F,\n\t\t\t);\n\t\t\tname = Shared;"
assert shared_anchor in text, "Shared group anchor not found"
text = text.replace(
    shared_anchor,
    "\t\t\t\tED8C0BDCADAB49BE919BD98F,\n\t\t\t\t%s,\n\t\t\t);\n\t\t\tname = Shared;" % file_ref,
    1)

# 4. Add buildFile to the Sources build phase that already contains the
# Navigation build file (the app target's phase).
nav_bf_id = "8E643A67EFE2E5412A58B2DC"
m = re.search(r"(isa = PBXSourcesBuildPhase;\s*\n\s*buildActionMask = 2147483647;\s*\n\s*files = \([^)]*?" + nav_bf_id + r",)", text, re.S)
assert m, "app Sources phase not found"
text = text[:m.end(1)] + "\n\t\t\t\t%s," % build_file + text[m.end(1):]

with open(path, "w") as f:
    f.write(text)
print("pbxproj updated")
