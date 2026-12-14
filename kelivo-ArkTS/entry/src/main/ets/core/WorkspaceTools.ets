import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import {
  clearDirectoryFiles,
  copyFileHandleBounded,
  ensureDir,
  readBinaryFileBounded,
  writeBinaryFile
} from './AttachmentStore';
import { Attachment, EnvVar, LocalWorkspace } from './Models';
import { readKey } from './Storage';
import { ToolExecutionOutput } from './ToolLoop';
import { RegisteredTool } from './ToolRegistry';
import {
  WorkspaceDiffLine,
  WorkspaceLineRangeCollector,
  WorkspaceLineRangeResult,
  WorkspacePreviewKind,
  WorkspaceTextSnapshot,
  WorkspaceTextValidation,
  MAX_GLOB_PATTERN_LENGTH,
  MAX_GLOB_WORK_BUDGET,
  MAX_GREP_STEP_BUDGET,
  MAX_WORKSPACE_EDIT_BYTES,
  MAX_WORKSPACE_EDIT_LINES,
  MAX_WORKSPACE_IMAGE_BYTES,
  MAX_WORKSPACE_IMPORT_BYTES,
  MAX_WORKSPACE_READ_OUTPUT_CHARS,
  MAX_WORKSPACE_READ_SCAN_BYTES,
  MAX_WORKSPACE_TEXT_READ_BYTES,
  MAX_WORKSPACE_WRITE_BYTES,
  allocateUniqueWorkspaceFileName,
  buildUnifiedDiff,
  compileSafeLinearRegex,
  encodeEditableTextSnapshot,
  isWorkspaceFileExistsError,
  matchSimpleGlob,
  previewKindForWorkspacePath,
  redactEnvSecrets,
  resolveSafeWorkspacePath,
  sanitizeSandboxWorkspaceId,
  sanitizeWorkspaceImportFileName,
  validateEditableTextBytes
} from './WorkspaceDiff';
export {
  WorkspacePreviewKind,
  WorkspaceTextSnapshot,
  WorkspaceTextValidation,
  MAX_WORKSPACE_EDIT_BYTES,
  MAX_WORKSPACE_EDIT_LINES,
  encodeEditableTextSnapshot,
  previewKindForWorkspacePath,
  validateEditableTextBytes
};

export interface WorkspaceFileItem {
  name: string;
  relPath: string;
  isDir: boolean;
  sizeBytes: number;
}

const WORKSPACE_IMPORT_TMP_PREFIX = '.kelivo_import_';
const activeImportReservations = new Set<string>();
const MAX_IMPORT_EXCLUSIVE_RETRIES = 32;

export function getWorkspacesBaseDir(filesDir: string): string {
  return `${filesDir}/workspaces`;
}

export async function createSandboxWorkspace(filesDir: string, id: string, name: string): Promise<LocalWorkspace> {
  const safeId = sanitizeSandboxWorkspaceId(id, (): string => util.generateRandomUUID(true));
  const root = `${getWorkspacesBaseDir(filesDir)}/${safeId}`;
  await ensureDir(root);
  return {
    id: safeId,
    name: name.trim().length > 0 ? name.trim() : '工作区',
    rootPath: root,
    createdAt: Date.now()
  };
}

export async function listWorkspaceTree(
  rootPath: string,
  relDir: string = '',
  recursive: boolean = false
): Promise<WorkspaceFileItem[]> {
  const targetDir = resolveSafeWorkspacePath(rootPath, relDir);
  await ensureDir(targetDir);
  const out: WorkspaceFileItem[] = [];
  await walkDir(targetDir, relDir.replace(/^\/+|\/+$/g, ''), recursive, out, 0);
  out.sort((a: WorkspaceFileItem, b: WorkspaceFileItem): number => {
    if (a.isDir !== b.isDir) {
      return a.isDir ? -1 : 1;
    }
    return a.relPath < b.relPath ? -1 : (a.relPath > b.relPath ? 1 : 0);
  });
  return out;
}

async function walkDir(
  absDir: string,
  relPrefix: string,
  recursive: boolean,
  out: WorkspaceFileItem[],
  depth: number
): Promise<void> {
  if (depth > 8 || out.length >= 600) {
    return;
  }
  let names: string[] = [];
  try {
    names = await fs.listFile(absDir);
  } catch (_) {
    return;
  }
  for (let i = 0; i < names.length; i++) {
    if (out.length >= 600) {
      break;
    }
    const name = names[i];
    if (name.startsWith(WORKSPACE_IMPORT_TMP_PREFIX)) {
      continue;
    }
    const absChild = `${absDir}/${name}`;
    const relChild = relPrefix.length > 0 ? `${relPrefix}/${name}` : name;
    try {
      const st = await fs.stat(absChild);
      const isDir = st.isDirectory();
      out.push({ name, relPath: relChild, isDir, sizeBytes: isDir ? 0 : st.size });
      if (isDir && recursive) {
        await walkDir(absChild, relChild, true, out, depth + 1);
      }
    } catch (_) {}
  }
}

export async function readWorkspaceText(
  rootPath: string,
  relPath: string,
  maxBytes: number = MAX_WORKSPACE_TEXT_READ_BYTES
): Promise<string> {
  const abs = resolveSafeWorkspacePath(rootPath, relPath);
  const bytes = await readBinaryFileBounded(abs, maxBytes);
  return util.TextDecoder.create('utf-8', { fatal: false }).decodeToString(bytes);
}

/**
 * Streams a workspace text file in bounded 64 KiB chunks to extract a requested 1-based line range
 * without allocating the entire file in memory. Rejects binary files (NUL bytes) immediately.
 */
export async function readWorkspaceLinesBounded(
  rootPath: string,
  relPath: string,
  startLine: number = 1,
  endLine: number = Number.MAX_SAFE_INTEGER
): Promise<WorkspaceLineRangeResult> {
  const abs = resolveSafeWorkspacePath(rootPath, relPath);
  const file = await fs.open(abs, fs.OpenMode.READ_ONLY);
  try {
    const collector = new WorkspaceLineRangeCollector(
      startLine,
      endLine,
      MAX_WORKSPACE_READ_OUTPUT_CHARS,
      MAX_WORKSPACE_READ_SCAN_BYTES
    );
    const decoder = util.TextDecoder.create('utf-8', { fatal: false });
    const buf = new ArrayBuffer(65536);
    while (!collector.isDone()) {
      const read = await fs.read(file.fd, buf);
      if (!read || read <= 0) {
        break;
      }
      const view = new Uint8Array(buf, 0, read);
      let hasNul = false;
      for (let i = 0; i < read; i++) {
        if (view[i] === 0) {
          hasNul = true;
          break;
        }
      }
      if (hasNul) {
        collector.pushChunk('', read, true);
        break;
      }
      const chunkText = decoder.decodeToString(view, { stream: true });
      if (!collector.pushChunk(chunkText, read, false)) {
        break;
      }
    }
    if (!collector.isDone()) {
      const tail = decoder.decodeToString(new Uint8Array(0), { stream: false });
      if (tail.length > 0) {
        collector.pushChunk(tail, 0, false);
      }
    }
    return collector.finish();
  } finally {
    await fs.close(file);
  }
}

export async function writeWorkspaceText(rootPath: string, relPath: string, content: string): Promise<void> {
  const abs = resolveSafeWorkspacePath(rootPath, relPath);
  const bytes = util.TextEncoder.create().encodeInto(content);
  if (bytes.length > MAX_WORKSPACE_WRITE_BYTES) {
    throw new Error(`写入内容超过工作区单文件上限 (${Math.round(MAX_WORKSPACE_WRITE_BYTES / (1024 * 1024))} MiB)`);
  }
  const slashIdx = abs.lastIndexOf('/');
  if (slashIdx > 0) {
    await ensureDir(abs.slice(0, slashIdx));
  }
  await writeBinaryFile(abs, bytes);
}

/** Open a workspace text file for safe preview editing (max 128 KiB, 2000 lines, no NUL bytes). */
export async function openWorkspaceTextSnapshot(rootPath: string, relPath: string): Promise<WorkspaceTextSnapshot> {
  const abs = resolveSafeWorkspacePath(rootPath, relPath);
  const bytes = await readBinaryFileBounded(abs, MAX_WORKSPACE_EDIT_BYTES);
  const check = validateEditableTextBytes(bytes);
  if (!check.ok) {
    throw new Error(check.reason || '该文件不支持预览编辑');
  }
  return {
    relPath,
    content: check.text,
    lineEnding: check.lineEnding,
    hasBom: check.hasBom,
    byteSize: bytes.length,
    lineCount: check.lineCount
  };
}

/** Persist edited preview text back to workspace preserving original line endings and UTF-8 BOM. */
export async function saveWorkspaceTextSnapshot(
  rootPath: string,
  snapshot: WorkspaceTextSnapshot,
  nextContent: string
): Promise<WorkspaceTextSnapshot> {
  const abs = resolveSafeWorkspacePath(rootPath, snapshot.relPath);
  const bytes = encodeEditableTextSnapshot(nextContent, snapshot.lineEnding, snapshot.hasBom);
  if (bytes.length > MAX_WORKSPACE_EDIT_BYTES) {
    throw new Error(`保存内容超过 ${Math.floor(MAX_WORKSPACE_EDIT_BYTES / 1024)} KiB 限制`);
  }
  const slashIdx = abs.lastIndexOf('/');
  if (slashIdx > 0) {
    await ensureDir(abs.slice(0, slashIdx));
  }
  await writeBinaryFile(abs, bytes);
  return {
    relPath: snapshot.relPath,
    content: nextContent.replace(/\r\n/g, '\n'),
    lineEnding: snapshot.lineEnding,
    hasBom: snapshot.hasBom,
    byteSize: bytes.length,
    lineCount: nextContent.length === 0 ? 1 : nextContent.replace(/\r\n/g, '\n').split('\n').length
  };
}

export async function deleteWorkspaceItem(rootPath: string, relPath: string): Promise<void> {
  const abs = resolveSafeWorkspacePath(rootPath, relPath);
  if (abs === rootPath.replace(/\/+$/, '')) {
    throw new Error('不能删除工作区根目录');
  }
  const st = await fs.stat(abs);
  if (st.isDirectory()) {
    await clearDirectoryFiles(abs);
    await fs.rmdir(abs);
  } else {
    await fs.unlink(abs);
  }
}

export async function importPickerFilesToWorkspace(
  ctx: common.UIAbilityContext,
  rootPath: string
): Promise<number> {
  await ensureDir(rootPath);
  const uris = await new picker.DocumentViewPicker(ctx).select({ maxSelectNumber: 10 });
  if (!uris || uris.length === 0) {
    return 0;
  }
  const normRootKey = rootPath.replace(/\\/g, '/').replace(/\/+$/, '').toLowerCase() + '/';
  const existingLowerNames = new Set<string>();
  try {
    const existing = await fs.listFile(rootPath);
    for (let i = 0; i < existing.length; i++) {
      existingLowerNames.add(existing[i].toLowerCase());
    }
  } catch (_) {}

  let count = 0;
  for (let i = 0; i < uris.length; i++) {
    const uri = uris[i];
    const parts = uri.split('/');
    const rawName = parts[parts.length - 1] || `import_${Date.now()}_${i}`;
    const safeName = sanitizeWorkspaceImportFileName(rawName, i);
    const file = await fs.open(uri, fs.OpenMode.READ_ONLY);
    const stagingName = WORKSPACE_IMPORT_TMP_PREFIX + util.generateRandomUUID(true).replace(/[^A-Za-z0-9_-]/g, '') + '.tmp';
    const stagingPath = resolveSafeWorkspacePath(rootPath, stagingName);
    let stagingCreated = false;
    let committed = false;
    let reservedKey = '';
    try {
      await copyFileHandleBounded(file, stagingPath, MAX_WORKSPACE_IMPORT_BYTES);
      stagingCreated = true;

      // Atomically publish via fs.moveFile(..., mode=1) which fails with EEXIST (13900015)
      // instead of overwriting if a concurrent import or write already owns the destination name.
      for (let attempt = 0; attempt < MAX_IMPORT_EXCLUSIVE_RETRIES; attempt++) {
        const uniqueName = allocateUniqueWorkspaceFileName(safeName, existingLowerNames, activeImportReservations, normRootKey);
        reservedKey = normRootKey + uniqueName.toLowerCase();
        const dest = resolveSafeWorkspacePath(rootPath, uniqueName);
        try {
          await fs.moveFile(stagingPath, dest, 1);
          committed = true;
          stagingCreated = false;
          break;
        } catch (moveErr) {
          activeImportReservations.delete(reservedKey);
          reservedKey = '';
          if (isWorkspaceFileExistsError(moveErr as Object)) {
            continue;
          }
          throw moveErr as Error;
        }
      }
      if (!committed) {
        throw new Error(`导入失败：目标文件名 ${safeName} 持续冲突，已中止以避免覆盖已有文件`);
      }
      count += 1;
    } finally {
      if (reservedKey.length > 0) {
        activeImportReservations.delete(reservedKey);
      }
      await fs.close(file);
      if (stagingCreated && !committed) {
        try { await fs.unlink(stagingPath); } catch (_) {}
      }
    }
  }
  return count;
}

export function buildWorkspaceTools(): RegisteredTool[] {
  return [
    {
      declaration: {
        name: 'read_file',
        description: '读取绑定沙箱工作区内的文本文件内容，支持指定起止行号（1-based）。',
        parametersJson:
          '{"type":"object","properties":{"path":{"type":"string","description":"工作区相对路径"},"start_line":{"type":"integer","description":"起始行号(从1开始)"},"end_line":{"type":"integer","description":"结束行号"}},"required":["path"]}'
      },
      source: 'workspace',
      requiresApproval: false
    },
    {
      declaration: {
        name: 'write_file',
        description: '在绑定沙箱工作区内创建或覆写文件，并生成统一 Diff 变更预览。',
        parametersJson:
          '{"type":"object","properties":{"path":{"type":"string","description":"相对路径"},"content":{"type":"string","description":"完整文件内容"}},"required":["path","content"]}'
      },
      source: 'workspace',
      requiresApproval: true
    },
    {
      declaration: {
        name: 'edit_file',
        description: '精确替换工作区文件内的指定文本块，并返回 Unified Diff 变更对比。',
        parametersJson:
          '{"type":"object","properties":{"path":{"type":"string","description":"相对路径"},"old_text":{"type":"string","description":"待替换的原文本"},"new_text":{"type":"string","description":"替换后的新文本"},"replace_all":{"type":"boolean","description":"是否替换全部匹配项"}},"required":["path","old_text","new_text"]}'
      },
      source: 'workspace',
      requiresApproval: true
    },
    {
      declaration: {
        name: 'list_dir',
        description: '列出绑定沙箱工作区目录下的文件和子目录。',
        parametersJson:
          '{"type":"object","properties":{"path":{"type":"string","description":"子目录相对路径，默认为根目录"},"recursive":{"type":"boolean","description":"是否递归列出"}}}'
      },
      source: 'workspace',
      requiresApproval: false
    },
    {
      declaration: {
        name: 'glob',
        description: '按通配符模式（如 **/*.ets, *.json）检索沙箱工作区内的文件列表。',
        parametersJson:
          '{"type":"object","properties":{"pattern":{"type":"string","description":"Glob 匹配模式"},"path":{"type":"string","description":"起始子目录"}},"required":["pattern"]}'
      },
      source: 'workspace',
      requiresApproval: false
    },
    {
      declaration: {
        name: 'grep',
        description: '在沙箱工作区文本文件中搜索指定关键词或正则表达式，返回匹配文件名与行号。',
        parametersJson:
          '{"type":"object","properties":{"pattern":{"type":"string","description":"关键词或正则表达式"},"path":{"type":"string","description":"限定子目录或单文件"},"regex":{"type":"boolean","description":"是否按正则匹配"}},"required":["pattern"]}'
      },
      source: 'workspace',
      requiresApproval: false
    },
    {
      declaration: {
        name: 'view_image',
        description: '读取工作区中的图片文件并作为视觉图像返回给模型查看。',
        parametersJson:
          '{"type":"object","properties":{"path":{"type":"string","description":"工作区图片相对路径"}},"required":["path"]}'
      },
      source: 'workspace',
      requiresApproval: false
    }
  ];
}

async function resolveAllEnvSecretValues(envVars: EnvVar[]): Promise<string[]> {
  const secrets: string[] = [];
  for (let i = 0; i < envVars.length; i++) {
    const val = await readKey(envVars[i].secretRef);
    if (val && val.length >= 4) {
      secrets.push(val);
    }
  }
  return secrets;
}

export async function executeWorkspaceTool(
  toolName: string,
  argsJson: string,
  workspace: LocalWorkspace | undefined,
  envVars: EnvVar[]
): Promise<ToolExecutionOutput> {
  if (!workspace) {
    return { text: '当前对话未绑定本地沙箱工作区，请在工作区设置或助手绑定中启用后再调用此工具。', isError: true };
  }
  let args: Record<string, Object> = {};
  try {
    args = JSON.parse(argsJson || '{}') as Record<string, Object>;
  } catch (_) {
    return { text: '参数 JSON 解析失败', isError: true };
  }
  const secretValues = await resolveAllEnvSecretValues(envVars);
  const root = workspace.rootPath;

  try {
    if (toolName === 'list_dir') {
      const sub = typeof args['path'] === 'string' ? (args['path'] as string) : '';
      const rec = Boolean(args['recursive']);
      const items = await listWorkspaceTree(root, sub, rec);
      if (items.length === 0) {
        return { text: '目录为空' };
      }
      const lines = items.map((it: WorkspaceFileItem): string =>
        it.isDir ? `[DIR]  ${it.relPath}/` : `[FILE] ${it.relPath} (${it.sizeBytes} B)`
      );
      return { text: redactEnvSecrets(lines.join('\n'), secretValues) };
    }

    if (toolName === 'read_file') {
      const rel = String(args['path'] || '');
      const start = typeof args['start_line'] === 'number' ? Math.max(1, Math.floor(args['start_line'] as number)) : 1;
      const end = typeof args['end_line'] === 'number' ? Math.floor(args['end_line'] as number) : Number.MAX_SAFE_INTEGER;
      const res = await readWorkspaceLinesBounded(root, rel, start, end);
      if (res.isBinary) {
        return { text: `无法以文本方式读取二进制文件: ${rel}`, isError: true };
      }
      return { text: redactEnvSecrets(res.text, secretValues) };
    }

    if (toolName === 'write_file') {
      const rel = String(args['path'] || '');
      const nextText = String(args['content'] ?? '');
      let oldText = '';
      try {
        oldText = await readWorkspaceText(root, rel);
      } catch (_) {}
      await writeWorkspaceText(root, rel, nextText);
      const diff = redactEnvSecrets(buildUnifiedDiff(rel, oldText, nextText), secretValues);
      return {
        text: `已写入 ${rel} (${nextText.length} 字符)`,
        diffText: diff.length > 0 ? diff : undefined
      };
    }

    if (toolName === 'edit_file') {
      const rel = String(args['path'] || '');
      const oldPart = String(args['old_text'] || '');
      const newPart = String(args['new_text'] ?? '');
      const replaceAll = Boolean(args['replace_all']);
      const current = await readWorkspaceText(root, rel);
      if (oldPart.length === 0 || current.indexOf(oldPart) < 0) {
        return { text: `未在 ${rel} 中找到指定的 old_text 原文`, isError: true };
      }
      const updated = replaceAll ? current.split(oldPart).join(newPart) : current.replace(oldPart, (): string => newPart);
      await writeWorkspaceText(root, rel, updated);
      const diff = redactEnvSecrets(buildUnifiedDiff(rel, current, updated), secretValues);
      return {
        text: `已局部更新 ${rel}`,
        diffText: diff.length > 0 ? diff : undefined
      };
    }

    if (toolName === 'glob') {
      const pattern = String(args['pattern'] || '**/*');
      if (pattern.trim().length > MAX_GLOB_PATTERN_LENGTH) {
        return { text: `Glob 模式长度超过上限 (${MAX_GLOB_PATTERN_LENGTH} 字符)`, isError: true };
      }
      const sub = typeof args['path'] === 'string' ? (args['path'] as string) : '';
      const all = await listWorkspaceTree(root, sub, true);
      const hits: string[] = [];
      const globBudget: number[] = [MAX_GLOB_WORK_BUDGET];
      for (let i = 0; i < all.length; i++) {
        if (!all[i].isDir && matchSimpleGlob(all[i].relPath, pattern, globBudget)) {
          hits.push(all[i].relPath);
        }
      }
      return { text: hits.length > 0 ? hits.join('\n') : '未匹配到任何文件' };
    }

    if (toolName === 'grep') {
      const rawPat = String(args['pattern'] || '');
      const sub = typeof args['path'] === 'string' ? (args['path'] as string) : '';
      const useRegex = Boolean(args['regex']);
      if (rawPat.length === 0) {
        return { text: 'pattern 不能为空', isError: true };
      }
      const all = await listWorkspaceTree(root, sub, true);
      const matches: string[] = [];
      const safeRe = useRegex ? compileSafeLinearRegex(rawPat, true) : undefined;
      const stepBudget: number[] = [MAX_GREP_STEP_BUDGET];
      const lowerNeedle = rawPat.toLowerCase();
      for (let i = 0; i < all.length && matches.length < 150; i++) {
        const item = all[i];
        if (item.isDir || item.sizeBytes > 512000) {
          continue;
        }
        try {
          const text = await readWorkspaceText(root, item.relPath, 512000);
          if (text.indexOf('\0') >= 0) {
            continue;
          }
          const lines = text.split('\n');
          for (let ln = 0; ln < lines.length && matches.length < 150; ln++) {
            const rawLine = lines[ln];
            const line = rawLine.endsWith('\r') ? rawLine.slice(0, rawLine.length - 1) : rawLine;
            const hit = safeRe ? safeRe.test(line, stepBudget) : line.toLowerCase().indexOf(lowerNeedle) >= 0;
            if (hit) {
              matches.push(`${item.relPath}:${ln + 1}: ${line.slice(0, 180)}`);
            }
          }
        } catch (err) {
          const msg = (err as Error)?.message || '';
          if (msg.indexOf('步数预算') >= 0) {
            const partial = matches.length > 0
              ? redactEnvSecrets(matches.join('\n'), secretValues) + '\n\n' + msg
              : msg;
            return { text: partial, isError: true };
          }
        }
      }
      return {
        text: matches.length > 0 ? redactEnvSecrets(matches.join('\n'), secretValues) : '未找到匹配内容'
      };
    }

    if (toolName === 'view_image') {
      const rel = String(args['path'] || '');
      const lower = rel.toLowerCase();
      if (!lower.endsWith('.png') && !lower.endsWith('.jpg') && !lower.endsWith('.jpeg') && !lower.endsWith('.webp') && !lower.endsWith('.gif')) {
        return { text: `view_image 仅支持常见图片格式 (.png/.jpg/.jpeg/.webp/.gif): ${rel}`, isError: true };
      }
      const abs = resolveSafeWorkspacePath(root, rel);
      const bytes = await readBinaryFileBounded(abs, MAX_WORKSPACE_IMAGE_BYTES);
      const mime = lower.endsWith('.png')
        ? 'image/png'
        : (lower.endsWith('.webp') ? 'image/webp' : (lower.endsWith('.gif') ? 'image/gif' : 'image/jpeg'));
      const b64 = new util.Base64Helper().encodeToStringSync(bytes);
      const att: Attachment = {
        name: rel,
        mime,
        data: b64,
        filePath: abs,
        sizeBytes: bytes.length,
        kind: 'image'
      };
      return { text: `已读取图像 ${rel} (${bytes.length} B)`, images: [att] };
    }
  } catch (e) {
    return { text: `工作区操作失败: ${(e as Error).message || String(e)}`, isError: true };
  }

  return { text: `未知工作区工具: ${toolName}`, isError: true };
}
