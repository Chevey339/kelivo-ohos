import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { pdfService } from '@kit.PDFKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { camera, cameraPicker } from '@kit.CameraKit';
import {
  Attachment,
  AttachmentKind,
  CompressedImageResult,
  Conversation,
  MessageVersion,
  resolveAttachmentHydrationMode,
  selectCompressedImageResult
} from './Models';
import { MediaBatchRecord } from './MediaCreationModels';
import { buildSafeAttachmentTargetPath } from './WorkspaceDiff';
import { extractZipEntryText } from './ZipReader';

export interface StorageBreakdown {
  databaseBytes: number;
  attachmentsBytes: number;
  snapshotsBytes: number;
  workspacesBytes: number;
  skillsBytes: number;
  totalBytes: number;
}

export interface StoredMediaEntry {
  filePath: string;
  fileName: string;
  byteSize: number;
  modifiedAt: number;
  mime: string;
  refConvId: string;
  refConvTitle: string;
  refMsgId: string;
  isOrphan: boolean;
}

const TEXT_EXTENSIONS: string[] = [
  'txt', 'md', 'markdown', 'csv', 'json', 'jsonl', 'xml', 'yaml', 'yml', 'toml',
  'ts', 'tsx', 'js', 'jsx', 'ets', 'dart', 'py', 'java', 'kt', 'swift', 'go', 'rs',
  'c', 'cpp', 'h', 'hpp', 'sh', 'sql', 'html', 'htm', 'css', 'scss', 'log', 'ini'
];

const IMAGE_EXTENSIONS: string[] = ['jpg', 'jpeg', 'png', 'webp'];
const AUDIO_EXTENSIONS: string[] = ['wav', 'mp3', 'm4a', 'ogg', 'aac', 'flac'];

export async function ensureDir(path: string): Promise<void> {
  try {
    const exists = await fs.access(path);
    if (!exists) await fs.mkdir(path, true);
  } catch (_) {
    try { await fs.mkdir(path, true); } catch (__) {}
  }
}

export async function writeBinaryFile(path: string, bytes: Uint8Array): Promise<void> {
  const file = await fs.open(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    let offset = 0;
    while (offset < bytes.length) {
      const slice = bytes.buffer.slice(bytes.byteOffset + offset, bytes.byteOffset + bytes.length);
      const written = await fs.write(file.fd, slice);
      if (written <= 0) throw new Error('写入文件失败');
      offset += written;
    }
    await fs.fsync(file.fd);
  } finally {
    await fs.close(file);
  }
}

export async function readBinaryFile(path: string): Promise<Uint8Array> {
  const file = await fs.open(path, fs.OpenMode.READ_ONLY);
  try {
    const size = (await fs.stat(file.fd)).size;
    const out = new Uint8Array(size);
    let offset = 0;
    while (offset < size) {
      const buf = new ArrayBuffer(Math.min(size - offset, 65536));
      const read = await fs.read(file.fd, buf);
      if (!read) break;
      out.set(new Uint8Array(buf, 0, read), offset);
      offset += read;
    }
    return out;
  } finally {
    await fs.close(file);
  }
}

export async function readBinaryFileBounded(path: string, maxBytes: number): Promise<Uint8Array> {
  const limit = Math.max(1, Math.floor(maxBytes));
  const file = await fs.open(path, fs.OpenMode.READ_ONLY);
  try {
    const size = (await fs.stat(file.fd)).size;
    if (size > limit) {
      throw new Error(`文件大小 (${Math.ceil(size / 1024)} KiB) 超过读取上限 (${Math.max(1, Math.round(limit / 1024))} KiB)`);
    }
    const out = new Uint8Array(size);
    let offset = 0;
    while (offset < size) {
      const buf = new ArrayBuffer(Math.min(size - offset, 65536));
      const read = await fs.read(file.fd, buf);
      if (!read) break;
      if (offset + read > limit) {
        throw new Error(`文件读取超过上限 (${Math.max(1, Math.round(limit / 1024))} KiB)`);
      }
      out.set(new Uint8Array(buf, 0, read), offset);
      offset += read;
    }
    return offset === size ? out : out.subarray(0, offset);
  } finally {
    await fs.close(file);
  }
}

export async function readFileHandleBytes(file: fs.File): Promise<Uint8Array> {
  const length = (await fs.stat(file.fd)).size;
  const bytes = new Uint8Array(length);
  let offset = 0;
  while (offset < length) {
    const chunk = new ArrayBuffer(Math.min(length - offset, 65536));
    const read = await fs.read(file.fd, chunk);
    if (!read) throw new Error('文件读取不完整');
    bytes.set(new Uint8Array(chunk, 0, read), offset);
    offset += read;
  }
  return bytes;
}

export async function copyFileHandleBounded(srcFile: fs.File, destPath: string, maxBytes: number): Promise<number> {
  const limit = Math.max(1, Math.floor(maxBytes));
  const length = (await fs.stat(srcFile.fd)).size;
  if (length > limit) {
    throw new Error(`导入文件大小 (${Math.ceil(length / (1024 * 1024))} MiB) 超过工作区单文件上限 (${Math.max(1, Math.round(limit / (1024 * 1024)))} MiB)`);
  }
  const dest = await fs.open(destPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  let totalWritten = 0;
  let exceeded = false;
  try {
    const buf = new ArrayBuffer(65536);
    while (true) {
      const read = await fs.read(srcFile.fd, buf);
      if (!read || read <= 0) break;
      if (totalWritten + read > limit) {
        exceeded = true;
        throw new Error(`导入文件超过工作区单文件上限 (${Math.max(1, Math.round(limit / (1024 * 1024)))} MiB)`);
      }
      const slice = read === buf.byteLength ? buf : buf.slice(0, read);
      let written = 0;
      while (written < read) {
        const w = await fs.write(dest.fd, written === 0 ? slice : slice.slice(written));
        if (w <= 0) throw new Error('写入工作区文件失败');
        written += w;
      }
      totalWritten += read;
    }
    await fs.fsync(dest.fd);
    return totalWritten;
  } finally {
    await fs.close(dest);
    if (exceeded) {
      try { await fs.unlink(destPath); } catch (_) {}
    }
  }
}

export async function compressImageWithMime(
  bytes: Uint8Array,
  mime: string,
  quality: number
): Promise<CompressedImageResult> {
  if (quality >= 98 && bytes.length <= 2 * 1024 * 1024) {
    return { bytes, mime };
  }
  const clamped = Math.max(25, Math.min(100, Math.round(quality)));
  const buf = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.length);
  const src = image.createImageSource(buf);
  const packer = image.createImagePacker();
  try {
    const targetMime = mime === 'image/png' ? 'image/jpeg' : mime;
    const packed = await packer.packToData(src, { format: targetMime, quality: clamped });
    const out = new Uint8Array(packed);
    return selectCompressedImageResult(bytes, mime, out, targetMime);
  } catch (_) {
    return { bytes, mime };
  } finally {
    try { await packer.release(); } catch (__) {}
    try { await src.release(); } catch (__) {}
  }
}

export async function compressImageBytes(bytes: Uint8Array, mime: string, quality: number): Promise<Uint8Array> {
  const result = await compressImageWithMime(bytes, mime, quality);
  return result.bytes;
}

function stripXmlEntities(text: string): string {
  return text
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&apos;/g, "'");
}

export function extractDocxXmlText(xml: string): string {
  const withBreaks = xml
    .replace(/<w:p[^>]*>/g, '\n')
    .replace(/<w:br[^>]*\/>/g, '\n')
    .replace(/<w:tab[^>]*\/>/g, '\t')
    .replace(/<[^>]+>/g, '');
  return stripXmlEntities(withBreaks).replace(/\n{3,}/g, '\n\n').trim();
}

export async function extractPdfTextFromPath(path: string, maxPages: number = 40): Promise<string> {
  const doc = new pdfService.PdfDocument();
  const status = doc.loadDocument(path);
  if (status !== pdfService.ParseResult.PARSE_SUCCESS) {
    throw new Error('PDF 解析失败（错误码 ' + status + '）');
  }
  try {
    const total = Math.min(doc.getPageCount(), maxPages);
    const parts: string[] = [];
    for (let i = 0; i < total; i++) {
      const page = doc.getPage(i);
      const txt = page.getTextContent().trim();
      if (txt) parts.push('[第 ' + (i + 1) + ' 页]\n' + txt);
    }
    if (doc.getPageCount() > maxPages) {
      parts.push('\n[已截取前 ' + maxPages + ' / ' + doc.getPageCount() + ' 页]');
    }
    return parts.join('\n\n') || '[PDF 未包含可提取的文本内容，建议使用具备视觉能力的模型查看截图]';
  } finally {
    try { doc.releaseDocument(); } catch (_) {}
  }
}

export async function saveAttachmentToSandbox(
  filesDir: string,
  _id: string,
  name: string,
  _mime: string,
  rawBytes: Uint8Array,
  _kind: AttachmentKind
): Promise<string> {
  const dir = filesDir + '/attachments';
  await ensureDir(dir);
  // Always generate an opaque sandbox filename instead of trusting caller-supplied attachment IDs.
  const target = buildSafeAttachmentTargetPath(filesDir, name, (): string => util.generateRandomUUID(true));
  await writeBinaryFile(target, rawBytes);
  return target;
}

export async function hydrateAttachmentData(att: Attachment): Promise<Attachment> {
  const mode = resolveAttachmentHydrationMode(att);
  if (mode === 'inline' || mode === 'none') return att;
  let data = '';
  if (mode === 'textFile' && att.textFilePath) {
    try {
      const textBytes = await readBinaryFile(att.textFilePath);
      data = util.TextDecoder.create('utf-8').decodeToString(textBytes);
    } catch (_) {
      if (att.filePath) {
        data = (await extractPdfTextFromPath(att.filePath)).slice(0, 512 * 1024);
      }
    }
  } else if (mode === 'pdfExtract' && att.filePath) {
    try {
      data = (await extractPdfTextFromPath(att.filePath)).slice(0, 512 * 1024);
    } catch (err) {
      data = '[PDF 读取失败: ' + ((err as Error).message || '未知错误') + ']';
    }
  } else if (mode === 'fileText' && att.filePath) {
    const bytes = await readBinaryFile(att.filePath);
    data = util.TextDecoder.create('utf-8').decodeToString(bytes);
  } else if (mode === 'fileBase64' && att.filePath) {
    const bytes = await readBinaryFile(att.filePath);
    data = new util.Base64Helper().encodeToStringSync(bytes);
  }
  return {
    name: att.name,
    mime: att.mime,
    data,
    id: att.id,
    filePath: att.filePath,
    textFilePath: att.textFilePath,
    sizeBytes: att.sizeBytes,
    kind: att.kind
  };
}

async function ingestFileUri(
  uri: string,
  context: common.UIAbilityContext,
  imageQuality: number,
  forceImageIfUnknown: boolean = false,
  maxTextMiB: number = 32
): Promise<Attachment> {
  const file = await fs.open(uri, fs.OpenMode.READ_ONLY);
  try {
    const clampedTextMiB = Math.max(1, Math.min(256, Math.round(maxTextMiB)));
    const maxTextBytes = clampedTextMiB * 1024 * 1024;
    const size = (await fs.stat(file.fd)).size;
    const rawName = file.name || ('file_' + util.generateRandomUUID(true).slice(0, 8));
    const ext = rawName.split('.').pop()?.toLowerCase() || '';
    const isLikelyText = TEXT_EXTENSIONS.includes(ext);
    const hardCap = isLikelyText ? Math.max(20 * 1024 * 1024, maxTextBytes) : 20 * 1024 * 1024;
    if (size > hardCap) {
      throw new Error(rawName + ` 超过 ${isLikelyText ? clampedTextMiB : 20} MiB 限制`);
    }
    const bytes = await readFileHandleBytes(file);
    const id = util.generateRandomUUID(true);

    if (IMAGE_EXTENSIONS.includes(ext) || (forceImageIfUnknown && !ext)) {
      const safeName = ext ? rawName : rawName + '.jpg';
      const mime = 'image/' + (ext === 'jpg' || !ext ? 'jpeg' : ext);
      const compressedResult = await compressImageWithMime(bytes, mime, imageQuality);
      const compressed = compressedResult.bytes;
      const finalMime = compressedResult.mime;
      if (compressed.length > 6 * 1024 * 1024) {
        throw new Error(safeName + ' 压缩后仍超过 6 MB');
      }
      const storageName = (finalMime === 'image/jpeg' && ext === 'png')
        ? safeName.replace(/\.png$/i, '.jpg')
        : safeName;
      const savedPath = await saveAttachmentToSandbox(context.filesDir, id, storageName, finalMime, compressed, 'image');
      return {
        id,
        name: safeName,
        mime: finalMime,
        data: new util.Base64Helper().encodeToStringSync(compressed),
        filePath: savedPath,
        sizeBytes: compressed.length,
        kind: 'image'
      };
    } else if (ext === 'pdf') {
      const tempPath = context.filesDir + '/attachments/' + id + '.pdf';
      const textPath = context.filesDir + '/attachments/' + id + '.txt';
      await ensureDir(context.filesDir + '/attachments');
      await writeBinaryFile(tempPath, bytes);
      let text = '';
      try {
        text = await extractPdfTextFromPath(tempPath);
      } catch (err) {
        text = '[PDF 读取失败: ' + ((err as Error).message || '未知错误') + ']';
      }
      const extracted = text.slice(0, 512 * 1024);
      await writeBinaryFile(textPath, util.TextEncoder.create().encodeInto(extracted));
      return {
        id,
        name: rawName,
        mime: 'text/plain',
        data: extracted,
        filePath: tempPath,
        textFilePath: textPath,
        sizeBytes: bytes.length,
        kind: 'pdf'
      };
    } else if (ext === 'docx') {
      const xml = await extractZipEntryText(bytes, 'word/document.xml', 16 * 1024 * 1024);
      const text = extractDocxXmlText(xml).slice(0, 512 * 1024);
      const savedPath = await saveAttachmentToSandbox(context.filesDir, id, rawName + '.txt', 'text/plain',
        util.TextEncoder.create().encodeInto(text), 'docx');
      return {
        id,
        name: rawName,
        mime: 'text/plain',
        data: text,
        filePath: savedPath,
        sizeBytes: bytes.length,
        kind: 'docx'
      };
    } else if (AUDIO_EXTENSIONS.includes(ext)) {
      const audioMime = ext === 'mp3' ? 'audio/mpeg' : 'audio/' + ext;
      const savedPath = await saveAttachmentToSandbox(context.filesDir, id, rawName, audioMime, bytes, 'audio');
      return {
        id,
        name: rawName,
        mime: audioMime,
        data: new util.Base64Helper().encodeToStringSync(bytes),
        filePath: savedPath,
        sizeBytes: bytes.length,
        kind: 'audio'
      };
    } else if (TEXT_EXTENSIONS.includes(ext) || bytes.length <= maxTextBytes) {
      if (bytes.length > maxTextBytes) {
        throw new Error(`${rawName} 文本附件上限为 ${clampedTextMiB} MiB`);
      }
      const text = util.TextDecoder.create('utf-8', { fatal: false }).decodeToString(bytes);
      const savedPath = await saveAttachmentToSandbox(context.filesDir, id, rawName, 'text/plain', bytes, 'text');
      return {
        id,
        name: rawName,
        mime: 'text/plain',
        data: bytes.length <= 512 * 1024 ? text : '',
        filePath: savedPath,
        sizeBytes: bytes.length,
        kind: 'text'
      };
    }
    throw new Error('不支持的文件类型: ' + rawName);
  } finally {
    await fs.close(file);
  }
}

export async function pickMultipleAttachments(
  context: common.UIAbilityContext,
  imageQuality: number = 85,
  maxTextMiB: number = 32
): Promise<Attachment[]> {
  const paths = await new picker.DocumentViewPicker(context).select({
    maxSelectNumber: 6,
    fileSuffixFilters: ['文档、图片与音频|.txt,.md,.csv,.json,.pdf,.docx,.jpg,.jpeg,.png,.webp,.wav,.mp3,.m4a,.ogg,.ts,.ets,.py,.js,.html,.css,.xml,.yaml,.yml,.log']
  });
  if (!paths.length) return [];
  const results: Attachment[] = [];
  for (let i = 0; i < paths.length; i++) {
    results.push(await ingestFileUri(paths[i], context, imageQuality, false, maxTextMiB));
  }
  return results;
}

export async function pickPhotoAttachments(
  context: common.UIAbilityContext,
  imageQuality: number = 85,
  pickerTheme: 'system' | 'light' | 'dark' = 'system'
): Promise<Attachment[]> {
  const opts = new photoAccessHelper.PhotoSelectOptions();
  opts.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
  opts.maxSelectNumber = 6;
  let is2601 = false;
  try {
    is2601 = typeof deviceInfo.apiAvailable === 'function' && deviceInfo.apiAvailable('26.0.1');
  } catch (_) {
    is2601 = false;
  }
  if (is2601) {
    if (pickerTheme === 'dark') {
      opts.pickerColorMode = photoAccessHelper.PickerColorMode.DARK;
    } else if (pickerTheme === 'light') {
      opts.pickerColorMode = photoAccessHelper.PickerColorMode.LIGHT;
    } else {
      opts.pickerColorMode = photoAccessHelper.PickerColorMode.AUTO;
    }
  }
  const res = await new photoAccessHelper.PhotoViewPicker().select(opts);
  const uris = res.photoUris || [];
  if (!uris.length) return [];
  const results: Attachment[] = [];
  for (let i = 0; i < uris.length; i++) {
    results.push(await ingestFileUri(uris[i], context, imageQuality, true));
  }
  return results;
}

export async function takePhotoAttachment(
  context: common.UIAbilityContext,
  imageQuality: number = 85
): Promise<Attachment | undefined> {
  const res = await cameraPicker.pick(
    context,
    [cameraPicker.PickerMediaType.PHOTO],
    { cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK }
  );
  if (res.resultCode !== 0 || !res.resultUri) {
    return undefined;
  }
  return await ingestFileUri(res.resultUri, context, imageQuality, true);
}

async function computeDirSize(dir: string): Promise<number> {
  try {
    if (!await fs.access(dir)) return 0;
    const names = await fs.listFile(dir);
    let total = 0;
    for (let i = 0; i < names.length; i++) {
      const p = dir + '/' + names[i];
      try {
        const st = await fs.stat(p);
        if (st.isDirectory()) total += await computeDirSize(p);
        else total += st.size;
      } catch (_) {}
    }
    return total;
  } catch (_) {
    return 0;
  }
}

export async function computeStorageBreakdown(filesDir: string, dbDir?: string): Promise<StorageBreakdown> {
  let dbBytes = 0;
  const rdbBase = dbDir || filesDir;
  try {
    const candidates = [rdbBase + '/rdb/kelivo.db', filesDir + '/workspace-v1.json'];
    for (let i = 0; i < candidates.length; i++) {
      if (await fs.access(candidates[i])) {
        dbBytes += (await fs.stat(candidates[i])).size;
      }
    }
  } catch (_) {}
  const attachmentsBytes = await computeDirSize(filesDir + '/attachments');
  const snapshotsBytes = await computeDirSize(filesDir + '/snapshots');
  const workspacesBytes = await computeDirSize(filesDir + '/workspaces');
  const skillsBytes = await computeDirSize(filesDir + '/skills');
  return {
    databaseBytes: dbBytes,
    attachmentsBytes,
    snapshotsBytes,
    workspacesBytes,
    skillsBytes,
    totalBytes: dbBytes + attachmentsBytes + snapshotsBytes + workspacesBytes + skillsBytes
  };
}

export async function clearDirectoryFiles(dir: string): Promise<number> {
  let removed = 0;
  try {
    if (!await fs.access(dir)) return 0;
    const names = await fs.listFile(dir);
    for (let i = 0; i < names.length; i++) {
      const p = dir + '/' + names[i];
      try {
        const st = await fs.stat(p);
        if (st.isDirectory()) {
          removed += await clearDirectoryFiles(p);
          await fs.rmdir(p);
        } else {
          await fs.unlink(p);
          removed++;
        }
      } catch (_) {}
    }
  } catch (_) {}
  return removed;
}

interface MediaRefLocation {
  convId: string;
  convTitle: string;
  msgId: string;
}

function guessMediaMime(name: string): string {
  const lower = name.toLowerCase();
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.webp')) return 'image/webp';
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
  if (lower.endsWith('.mp4')) return 'video/mp4';
  if (lower.endsWith('.wav')) return 'audio/wav';
  if (lower.endsWith('.mp3')) return 'audio/mpeg';
  return 'application/octet-stream';
}

function registerPathRef(map: Map<string, MediaRefLocation>, path: string | undefined, loc: MediaRefLocation): void {
  if (!path) return;
  map.set(path, loc);
  const slash = path.lastIndexOf('/');
  if (slash >= 0) {
    map.set(path.slice(slash + 1), loc);
  }
}

function registerAttRef(map: Map<string, MediaRefLocation>, att: Attachment | undefined, loc: MediaRefLocation): void {
  if (!att) return;
  registerPathRef(map, att.filePath, loc);
  registerPathRef(map, att.textFilePath, loc);
}

/** Scan stored sandbox media/attachment files and resolve referencing conversations, messages & Media Studio batches. */
export async function scanStoredMediaItems(
  filesDir: string,
  conversations: Conversation[],
  mediaBatches: MediaBatchRecord[] = []
): Promise<StoredMediaEntry[]> {
  const refMap = new Map<string, MediaRefLocation>();
  for (let ci = 0; ci < conversations.length; ci++) {
    const conv = conversations[ci];
    for (let mi = 0; mi < conv.messages.length; mi++) {
      const msg = conv.messages[mi];
      const loc: MediaRefLocation = { convId: conv.id, convTitle: conv.title || '未命名对话', msgId: msg.id };
      registerAttRef(refMap, msg.attachment, loc);
      if (msg.attachments) {
        for (let i = 0; i < msg.attachments.length; i++) {
          registerAttRef(refMap, msg.attachments[i], loc);
        }
      }
      if (msg.generatedImages) {
        for (let i = 0; i < msg.generatedImages.length; i++) {
          registerAttRef(refMap, msg.generatedImages[i], loc);
        }
      }
      if (msg.versions) {
        for (let vi = 0; vi < msg.versions.length; vi++) {
          const ver: MessageVersion = msg.versions[vi];
          if (ver.generatedImages) {
            for (let i = 0; i < ver.generatedImages.length; i++) {
              registerAttRef(refMap, ver.generatedImages[i], loc);
            }
          }
        }
      }
    }
  }
  for (let bi = 0; bi < mediaBatches.length; bi++) {
    const batch = mediaBatches[bi];
    const loc: MediaRefLocation = {
      convId: '',
      convTitle: '媒体创作工坊',
      msgId: batch.id
    };
    if (batch.outputs) {
      for (let oi = 0; oi < batch.outputs.length; oi++) {
        registerPathRef(refMap, batch.outputs[oi].filePath, loc);
      }
    }
  }

  const dirs = [filesDir + '/attachments', filesDir + '/media'];
  const entries: StoredMediaEntry[] = [];
  for (let di = 0; di < dirs.length; di++) {
    const dir = dirs[di];
    try {
      if (!await fs.access(dir)) continue;
      const names = await fs.listFile(dir);
      for (let i = 0; i < names.length; i++) {
        const name = names[i];
        const fullPath = dir + '/' + name;
        try {
          const st = await fs.stat(fullPath);
          if (st.isDirectory()) continue;
          const loc = refMap.get(fullPath) || refMap.get(name);
          entries.push({
            filePath: fullPath,
            fileName: name,
            byteSize: st.size,
            modifiedAt: st.mtime || 0,
            mime: guessMediaMime(name),
            refConvId: loc ? loc.convId : '',
            refConvTitle: loc ? loc.convTitle : '',
            refMsgId: loc ? loc.msgId : '',
            isOrphan: !loc
          });
        } catch (_) {}
      }
    } catch (_) {}
  }

  entries.sort((a: StoredMediaEntry, b: StoredMediaEntry): number => b.byteSize - a.byteSize);
  return entries;
}

export async function deleteStoredMediaFile(filePath: string): Promise<boolean> {
  try {
    if (await fs.access(filePath)) {
      await fs.unlink(filePath);
      return true;
    }
  } catch (_) {}
  return false;
}

export async function cleanOrphanAttachments(entries: StoredMediaEntry[]): Promise<number> {
  let removed = 0;
  for (let i = 0; i < entries.length; i++) {
    if (entries[i].isOrphan) {
      const ok = await deleteStoredMediaFile(entries[i].filePath);
      if (ok) removed++;
    }
  }
  return removed;
}
