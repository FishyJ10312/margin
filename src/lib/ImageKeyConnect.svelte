<script lang="ts">
 // One step from a pasted OpenAI key to a working image route. The backend
 // checks it with a free model listing, picks a model and keeps the key.
 import {invoke} from '@tauri-apps/api/core';
 import {onDestroy} from 'svelte';
 import {t} from './i18n';
 import type {ImageKeyState} from './types';
 export let onconnected:(state:ImageKeyState)=>void;
 export let id='openai-image-key';
 let key='',connecting=false,problem='',alive=true;
 onDestroy(()=>{alive=false;key='';});
 async function connect(){
  if(connecting||!key.trim())return;
  connecting=true;problem='';
  try{const state=await invoke<ImageKeyState>('connect_image_key',{key});if(!alive)return;key='';onconnected(state);}
  catch(error){if(alive)problem=String(error);}finally{if(alive)connecting=false;}
 }
 function openKeys(){void invoke('open_openai_keys').catch(error=>{if(alive)problem=String(error);});}
</script>
<!-- A div, not a form: it also sits inside the generation form. -->
<div class="key-connect">
 <label class="field-label" for={id}>OpenAI API Key</label>
 <div class="key-row"><input {id} class="full-width" type="password" bind:value={key} placeholder="sk-…" autocomplete="off" autocapitalize="none" autocorrect="off" spellcheck="false" maxlength="512" readonly={connecting} aria-describedby="{id}-help" on:input={()=>problem=''} on:keydown={event=>{if(event.key==='Enter'){event.preventDefault();void connect();}}}/><button type="button" class="button primary compact" disabled={connecting||!key.trim()} on:click={connect}>{$t(connecting?'验证中…':'连接')}</button></div>
 <p id="{id}-help" class="field-help">{$t('只发一次免费的验证请求，读出这个 Key 能用的图像模型。Key 保存在本机，只会发给 api.openai.com。')} <button type="button" class="text-button" on:click={openKeys}>{$t('去 OpenAI 创建 Key')}</button></p>
 {#if problem}<p class="field-error" role="alert">{$t(problem)}</p>{/if}
</div>
<style>
.key-connect{margin:0;}.key-row{display:flex;gap:8px;align-items:center;}.key-row input{min-width:0;flex:1;}.key-row .button{flex:none;}.key-connect .field-help .text-button{display:inline;padding:0;}
</style>
