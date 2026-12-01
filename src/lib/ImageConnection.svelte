<script lang="ts">
 import {invoke} from '@tauri-apps/api/core';
 import {onDestroy,onMount} from 'svelte';
 import ImageKeyConnect from './ImageKeyConnect.svelte';
 import {Eye,EyeOff,RefreshCw} from '@lucide/svelte';
 import {t} from './i18n';
 import {isOpenAiImageApi} from './image-api-config';
 import type {ImageConfig,ImageKeyState} from './types';
 export let value:ImageConfig;
 export let apiKey='';
 export let keyOrigin='';
 function origin(url:string){try{return new URL(url).origin;}catch{return '';}}
 $: if(apiKey&&keyOrigin!==origin(value.baseUrl)){apiKey='';keyOrigin='';}
 export let recommendedModels:string[]=[];
 export let codexPath:string|null=null;
 export let loggedIn=false;
 export let onchoose:()=>void;
 export let onreset:()=>void;
 export let oninvalidate:()=>void;
 let remoteModels:string[]|null=null,listing=false,manual=false,reveal=false;
 let status='',problem='',active=true;
 $: modelOptions=Array.from(new Set([...(remoteModels??recommendedModels),value.model].filter(Boolean)));
 // ChatGPT plans can't paint through Margin; an OpenAI key connected once is.
 let keyState:ImageKeyState|null=null;
 $: keySaved=!!keyState?.connected&&isOpenAiImageApi(value.baseUrl);
 onMount(async()=>{if(value.provider==='chatgpt'){value={...value,provider:'openai'};}try{keyState=await invoke<ImageKeyState>('image_key_state');if(active&&keyState.models.length&&!remoteModels)remoteModels=keyState.models;}catch{keyState=null;}});
 function keyConnected(state:ImageKeyState){keyState=state;value={...value,...state.image};remoteModels=state.models;apiKey='';status=$t('已连接，读取到 {0} 个可用图像模型',{0:state.models.length});problem='';oninvalidate();}
 async function forgetKey(){try{keyState=await invoke<ImageKeyState>('forget_image_key');remoteModels=null;status='';oninvalidate();}catch(e){problem=String(e);}}
 onDestroy(()=>{active=false;});
 function changed(){status='';problem='';oninvalidate();}
 function providerChanged(){remoteModels=null;manual=false;reveal=false;changed();}
 function selectModel(event:Event){const selected=(event.currentTarget as HTMLSelectElement).value;manual=selected==='__custom__';if(!manual)value={...value,model:selected};changed();}
 async function loadModels(){
  if(listing)return;listing=true;status='';problem='';
  try{const models=await invoke<string[]>('list_image_models',{config:value,apiKey});if(active){remoteModels=models;status=$t('已读取 {0} 个 GPT 图像模型',{0:models.length});}}
  catch(e){if(active)problem=String(e);}finally{if(active)listing=false;}
 }
</script>
<section class="image-connection" aria-labelledby="image-connection-title">
 <h3 id="image-connection-title">{$t('生图入口')}</h3>
 <label class="field-label" for="image-provider">{$t('生成服务')}</label>
 <select id="image-provider" name="image-provider" bind:value={value.provider} disabled={listing} on:change={providerChanged}>
  <option value="openai">{$t('OpenAI API Key · 推荐，一次连接')}</option>
  <option value="codex">{$t('本机 Codex · 使用现有登录')}</option>
 </select>
 {#if value.provider==='chatgpt'}
  <p class="image-billing">{$t('使用模型配置里登录的 ChatGPT 账号出图，消耗该账号套餐的生图额度。不需要 API Key，也不用安装 Codex。')}</p>
  <p class="field-help">{$t('目前用于绘制材质和整幅边框。如果套餐不支持生图，会直接告诉你原因。')}</p>
 {:else if value.provider==='codex'}
  <p class="connection-status">{$t(codexPath?(loggedIn?'检测到本机 Codex 登录':'检测到 Codex，请先在 Codex 中登录'):'尚未找到 Codex，可在高级连接中选择程序')}</p>
  <p class="field-help">{$t('图像模型由 Codex 内置工具管理；此入口使用 Codex 额度。')}</p>
  <details class="advanced-watermark"><summary>{$t('高级连接')}</summary>
   <label class="field-label" for="image-codex-model">{$t('Codex 推理模型（可选，不是图像模型 ID）')}</label>
   <input id="image-codex-model" name="image-codex-model" class="full-width" bind:value={value.codexModel} maxlength="200" autocapitalize="none" spellcheck="false" on:input={changed}/>
   <button type="button" class="file-button" on:click={onchoose}><span>{codexPath||$t('选择 Codex 可执行文件')}</span></button>
   <button type="button" class="text-button" on:click={onreset}>{$t('恢复自动检测')}</button>
  </details>
 {:else}
  <p class="image-billing">{$t('用你的 OpenAI API 额度出图，单独计费，不占 ChatGPT 套餐；不会使用本机 Codex 登录。')}</p>
  {#if keySaved}
   <p class="connection-status">{$t('已连接 Key {0}',{0:keyState?.hint||''})} <button type="button" class="text-button" on:click={forgetKey}>{$t('移除 Key')}</button></p>
  {:else if isOpenAiImageApi(value.baseUrl)}
   <ImageKeyConnect id="settings-image-key" onconnected={keyConnected}/>
  {/if}
  <details class="advanced-watermark" open={!isOpenAiImageApi(value.baseUrl)}><summary>{$t('高级：兼容服务')}</summary>
  <label class="field-label model-field" for="image-base-url">Base URL</label>
  <input id="image-base-url" name="image-base-url" class="full-width" type="url" required maxlength="2048" bind:value={value.baseUrl} readonly={listing} autocapitalize="none" autocorrect="off" spellcheck="false" aria-describedby="image-base-help" on:input={()=>{remoteModels=null;changed();}}/>
  <p id="image-base-help" class="field-help">{$t('默认 OpenAI 官方地址；兼容服务需支持 Images API 和透明 PNG。')}</p>
  <label class="field-label model-field" for="image-api-key">API Key</label>
  <div class="image-key"><input id="image-api-key" name="image-api-key" class="full-width" type={reveal?'text':'password'} bind:value={apiKey} readonly={listing} autocomplete="new-password" autocapitalize="none" autocorrect="off" spellcheck="false" aria-describedby="image-key-help" on:input={()=>{keyOrigin=origin(value.baseUrl);changed();}}/><button type="button" class="icon-button" aria-pressed={reveal} aria-label={$t(reveal?'隐藏 API Key':'显示 API Key')} on:click={()=>reveal=!reveal}>{#if reveal}<EyeOff size={15}/>{:else}<Eye size={15}/>{/if}</button></div>
  <p id="image-key-help" class="field-help">{$t('只保留在本次软件会话内，不写入设置；用于兼容服务，或临时代替已保存的 Key。')}</p>
  {#if apiKey}<button type="button" class="text-button" disabled={listing} on:click={()=>{apiKey='';changed();}}>{$t('清除 Key')}</button>{/if}
  </details>
  <div class="field-title model-field"><label class="field-label" for="image-model">{$t('图像模型')}</label><button type="button" class="text-button" disabled={listing} on:click={loadModels}><RefreshCw size={12} class={listing?'spin':''}/>{$t(listing?'读取中…':'读取可用模型')}</button></div>
  <select id="image-model" name="image-model" value={manual?'__custom__':value.model} disabled={listing} on:change={selectModel}>
   {#each modelOptions as model}<option value={model}>{model}{remoteModels&&!remoteModels.includes(model)?$t("（当前选择，接口未列出）"):""}</option>{/each}<option value="__custom__">{$t('手动填写模型 ID')}</option>
  </select>
  {#if manual}<label class="field-label model-field" for="image-custom-model">{$t('自定义图像模型 ID')}</label><input id="image-custom-model" name="image-custom-model" class="full-width" bind:value={value.model} required maxlength="200" pattern="[A-Za-z0-9._:\/\-]+" readonly={listing} autocapitalize="none" autocorrect="off" spellcheck="false" on:input={changed}/>{/if}
  <p class="field-help">{$t('Flare 适合快速生成；Sunburst 偏向精细编辑。选择模型不会自动发起生图请求。')}</p>
  {#if status}<p class="field-help" role="status">{status}</p>{/if}
  {#if problem}<p class="field-error" role="alert">{$t(problem)}</p>{/if}
  <div class="image-options"><div><label class="field-label" for="image-quality">{$t('生成质量')}</label><select id="image-quality" name="image-quality" bind:value={value.quality} on:change={changed}><option value="low">{$t('低 · 更快')}</option><option value="medium">{$t('中 · 均衡')}</option><option value="high">{$t('高 · 更多细节')}</option></select></div><div><label class="field-label" for="image-size">{$t('素材画布')}</label><select id="image-size" name="image-size" bind:value={value.size} on:change={changed}><option value="1024x1024">1024 × 1024</option><option value="1536x1024">1536 × 1024</option><option value="1024x1536">1024 × 1536</option></select></div></div>
  <p class="field-help">{$t('完整插画边框自动跟随最终画幅。这里的尺寸用于独立装饰素材。')}</p>
 {/if}
</section>
<style>
.image-connection{margin-block:18px 10px;padding-block-start:14px;border-top:1px solid var(--border);}h3{font-size:13px;font-weight:550;margin-block-end:12px;}.image-key{display:flex;align-items:center;gap:6px;}.image-key input{min-width:0;flex:1;}.image-options{display:grid;grid-template-columns:1fr 1fr;gap:12px;margin-block-start:14px;}.image-options>div{min-width:0;}.image-options select{width:100%;}.image-billing{font-size:11px;line-height:1.8;background:var(--surface-soft);padding:10px;border-radius:6px;margin-block:10px;}
</style>
