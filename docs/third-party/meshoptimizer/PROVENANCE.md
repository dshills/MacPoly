# meshoptimizer decoder source

MacPoly uses the codec subset of [meshoptimizer v1.3](https://github.com/zeux/meshoptimizer/releases/tag/v1.3), licensed under [MIT](LICENSE.md). The pinned [upstream commit](https://github.com/zeux/meshoptimizer/commit/9e1f07b159d3cb777f1c67ed31fc11fd117986f4) was marked verified by GitHub. The archive was checked against its Git tree and each selected source blob. Four unmodified upstream files live in `Sources/PolyGeometry/src/vendor/meshoptimizer`. Only the bounded decoder and filters are called by the import path. The codec implementation units also define encoding routines.

SHA-256 for the [source archive](https://codeload.github.com/zeux/meshoptimizer/tar.gz/9e1f07b159d3cb777f1c67ed31fc11fd117986f4) is `e753b45fbc410031bd69cb278180ae31fa0d5430d0c3e662e3a3b100467ce0b3`. SHA-256 for each selected upstream file follows.

```
f03037ca7bad1e3eb7f4a63fa6084a8baabd5ba30d3c239a9a7f35705d873e26 LICENSE.md
e3688ef553f603391747895a5c221ef1528574cc7f8173782417a96cb531f61b src/meshoptimizer.h
2b98ede67ab4731e8ab54da794c46b735d659ea360666fe66bc5725c027fff6e src/indexcodec.cpp
6af26a85ed38daffb97d988e9704ffc257c690af05048304044bfc786699550f src/vertexcodec.cpp
780e7f95024b577b8adcb8ee2a2e442294ebd62a1b6aaf37627fc1ff3cac4ff3 src/vertexfilter.cpp
```
