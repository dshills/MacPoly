# After the restart (claude/group-assets, unfinished)

Remove this file before the merge.

Was running: a build and tests without graphics. Stopped for the restart of DavinPro4 on 2026-12-24.

Next:
1. Run `.build/snap/groups.sh` (build, script files, PolyCore, PolyStorage and MCP tests). It is not tracked. If it is gone: build with xcodegen, write the script files again, then run NodeGroupAssetTests, AssetTests, AssetPoseNodeTests, BoneAttachmentTests, GeometryGroupTests, NodeGroupStorageTests, GeometryGroupStorageTests, AssetStorageTests, EarlierLinkTests, GeometryGroupMCPTests, ScriptToolsTests/testCheckedInToolListIsCurrent and CommandCoverageTests.
2. Before the last fix 57 of 58 tests passed. The last one (testAGroupThatNoObjectUsesBringsWhatItReadsOnce) found that a group without users lost what it reads. The fix is committed but not built.
3. Picture of a group in the library and of the path bar in dark and light, once graphics are allowed again.
4. Send the hash to the coordinator.

claude/asset-pictures (7564b5d6) is done and waits for the laptop's pictures.
