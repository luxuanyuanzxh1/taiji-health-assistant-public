import {mkdir,cp,copyFile,writeFile} from 'node:fs/promises';
import {join} from 'node:path';
const root=process.cwd(),out=join(root,'web/runtime');
await mkdir(join(out,'vendor'),{recursive:true});
await cp(join(root,'node_modules/@mediapipe/tasks-vision/wasm'),join(out,'vendor/vision'),{recursive:true});
await mkdir(join(out,'vendor/ort-1.18.0'),{recursive:true});
const {readdir}=await import('node:fs/promises');
// The matching non-threaded, non-SIMD runtime avoids the iPad initialization OOM.
await copyFile(join(root,'node_modules/onnxruntime-web/dist/ort-wasm.wasm'),join(out,'vendor/ort-1.18.0/ort-wasm.wasm'));
await mkdir(join(out,'vendor/vad'),{recursive:true});
for(const file of await readdir(join(root,'node_modules/@ricky0123/vad-web/dist')))if(file.endsWith('.onnx')||file.startsWith('vad.worklet'))await copyFile(join(root,'node_modules/@ricky0123/vad-web/dist',file),join(out,'vendor/vad',file));
await mkdir(join(out,'models'),{recursive:true});
await copyFile(join(root,'ios/Runner/pose_landmarker_lite.task'),join(out,'models/pose_landmarker_lite.task'));
await cp(join(root,'ios/Runner/Audio'),join(out,'audio'),{recursive:true});
await mkdir(join(root,'web/icons'),{recursive:true});
await copyFile(join(root,'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-60x60@3x.png'),join(root,'web/icons/icon.png'));
await mkdir(join(out,'licenses'),{recursive:true});
for(const [name,file] of [['vad','@ricky0123/vad-web/LICENSE'],['mediapipe','@mediapipe/tasks-vision/LICENSE'],['onnx','onnxruntime-web/LICENSE']]) {
  try{await copyFile(join(root,'node_modules',file),join(out,'licenses',`${name}.txt`));}catch{}
}
await copyFile(join(root,'ios/Runner/MediaPipeNotices.txt'),join(out,'licenses/mediapipe-notices.txt'));
await writeFile(join(out,'licenses/README.txt'),'Browser models and runtimes run on this device. See included package/model licenses and source provenance.');
console.log('浏览器模型、音频和许可资源已复制。');
