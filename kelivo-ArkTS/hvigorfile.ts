import fs from 'fs';
import path from 'path';
import { hvigor, Json5Reader } from '@ohos/hvigor';
import { appTasks, OhosAppContext, OhosPluginId } from '@ohos/hvigor-ohos-plugin';

// Optionally merge local, gitignored signing config from build-profile.local.json5
// so clean checkouts and CI runners build unsigned HAPs without machine-local signing files.
hvigor.nodesEvaluated(() => {
  const rootNode = hvigor.getRootNode();
  const localProfilePath = path.resolve(rootNode.getNodePath(), 'build-profile.local.json5');
  if (!fs.existsSync(localProfilePath)) {
    return;
  }
  const appContext = rootNode.getContext(OhosPluginId.OHOS_APP_PLUGIN) as OhosAppContext | undefined;
  if (!appContext) {
    return;
  }
  const localObj = Json5Reader.getJson5Obj(localProfilePath);
  const localApp = localObj?.app ?? localObj;
  if (!localApp || !Array.isArray(localApp.signingConfigs) || localApp.signingConfigs.length === 0) {
    return;
  }
  const buildProfile = appContext.getBuildProfileOpt();
  buildProfile.app = buildProfile.app || {};
  buildProfile.app.signingConfigs = localApp.signingConfigs;
  const targetSigningName: string | undefined =
    typeof localApp.signingConfig === 'string' && localApp.signingConfig.length > 0
      ? localApp.signingConfig
      : localApp.signingConfigs[0]?.name;
  if (targetSigningName && Array.isArray(buildProfile.app.products)) {
    for (const product of buildProfile.app.products) {
      if (product && product.name === 'default' && !product.signingConfig) {
        product.signingConfig = targetSigningName;
      }
    }
  }
  appContext.setBuildProfileOpt(buildProfile);
});

export default {
  system: appTasks, /* Built-in plugin of Hvigor. It cannot be modified. */
  plugins: []       /* Custom plugin to extend the functionality of Hvigor. */
}