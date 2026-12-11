<script lang="ts">
  import {t,language} from './i18n';
 import { onMount,onDestroy,tick } from 'svelte';
 import { invoke } from '@tauri-apps/api/core';
 import { open } from '@tauri-apps/plugin-dialog';
 import ArtDirection from './ArtDirection.svelte';
 import ImageKeyConnect from './ImageKeyConnect.svelte';
 import {defaultImageConfig,defaultFrameDesign,piProviders} from './types';
 import {isOpenAiImageApi} from './image-api-config';
 import {captionFont,suggestionSettings} from './art-caption';
 import type {FontOption,FrameDesign} from './types';
 import { X, LoaderCircle, WandSparkles, RotateCcw } from '@lucide/svelte';

 import type { AiConfig, AiPhoto, AiState, ImageKeyState, FrameSuggestion, Photo, RenderSettings, PreviewResult,GeneratedArt,ChatGptDiagnostic,ChatGptState,ChatGptModel,PiCatalog } from './types';
 export let photo: Photo;
 export let initialConfig:AiConfig|null=null;
 export let onconfigure:(config:AiConfig,target:'analysis'|'image')=>void;
 export let initialMode:'design'|'refine'|'image'='design';
 let mode=initialMode;
 export let imageTarget:'frame'|'sticker'='frame';
 $: imageTask=mode==='image'||mode==='refine'&&!!baseSettings.artwork?.frameImage;
 $: completeFrame=imageTask&&(mode==='refine'||imageTarget==='frame');
 let reference=false,refined=false;
 export let count: number;
 export let baseSettings:RenderSettings;
 export let apiKey = '';
 export let apiOrigin='';
 export let imageApiKey='';
 export let imageApiOrigin='';
 export let onapply: (suggestion: FrameSuggestion) => void;
 export let onsavetemplate:(suggestion:FrameSuggestion)=>void;
 export let onclose: () => void;
 let dialog: HTMLDialogElement;
 let config: AiConfig = {frameDesign:{...defaultFrameDesign,colors:[...defaultFrameDesign.colors]},image:{...defaultImageConfig},provider:'codex',baseUrl:'',model:'',codexPath:null,styleDirection:'',designDensity:'auto'};
 const origin=(url:string)=>{try{return new URL(url).origin;}catch{return '';}};
 $: if(!loading&&apiKey&&apiOrigin!==origin(config.baseUrl)){apiKey='';apiOrigin='';}
 $: if(!loading&&imageApiKey&&imageApiOrigin!==origin(config.image.baseUrl)){imageApiKey='';imageApiOrigin='';}
 $: missingImageKey = imageTask && config.image.provider === 'openai' && isOpenAiImageApi(config.image.baseUrl) &&
   !imageKeySaved && (!imageApiKey.trim() || imageApiOrigin !== origin(config.image.baseUrl));
 // A key connected once is kept by the app and used for the official API only.
 let imageKey:ImageKeyState|null=null;
 $: imageKeySaved=!!imageKey?.connected&&isOpenAiImageApi(config.image.baseUrl);
 $: panelImageModels=Array.from(new Set([config.image.model,...(imageKey?.models.length?imageKey.models:recommendedImageModels)].filter(Boolean)));
 let recommendedImageModels:string[]=[];
 let prepared: AiPhoto | null = null;
 let busy = false, loading = true, consent = false,alive=true;
 let cancelRequested=false,needsPreparation=false;
 let appPromptCopied=false;
 // A person whose plan cannot paint through Margin can make the material in
 // the ChatGPT app and bring it back; nothing is sent by Margin on this route.
 $: appRoute=completeFrame&&mode!=='refine'&&config.frameDesign.material!=='none'&&imageNeedsSetup;
 let resultReceived=false,cancelledLocalPreview=false;
 let chatgptReady=false,chatgptLabel='';
 // A signed-in ChatGPT account can also paint materials, so people who only
 // have ChatGPT never need Codex or an API key.
 let chatgptConnected=false;
 let connectionProblem='',connectionChecking=false;
 let piReady=false;
 let codexReady=false,codexDetected=false;
 let initialization=0;
 let generationPhase:'prepare'|'request'|'preview'|'cancel'='prepare';
 let elapsedSeconds=0;
 let elapsedTimer:ReturnType<typeof setInterval>|undefined;
 $: chatgptImage=imageTask&&config.image.provider==='chatgpt';
 // With local Codex ready, a missing key is a choice between the two, not a setup step.
 $: imageNeedsSetup=imageTask&&(config.image.provider==='chatgpt'||config.image.provider==='codex'&&!codexReady||missingImageKey&&!codexReady);
 $: generationReady = imageTask ? !missingImageKey && (config.image.provider==='codex'?codexReady:config.image.provider==='chatgpt'?chatgptConnected&&completeFrame:true)
   : config.provider === 'chatgpt' ? chatgptReady : config.provider === 'pi' ? piReady : true;
 $: generationStatus=$t(generationPhase==='cancel'?'正在取消请求…':generationPhase==='prepare'?'正在准备生图任务…':generationPhase==='preview'?'已收到模型结果，正在本机合成预览…':imageTask?(config.image.provider==='chatgpt'?'等待 ChatGPT 生图，最多约 5 分钟…':config.image.provider==='codex'?'等待 Codex 生图，最多约 5 分钟…':'等待 GPT Image API 出图，最多约 5 分钟…'):'正在分析照片，完成后可预览和选择…');
 $: connectionName=config.provider==='pi'?'Pi · '+(piProviders.find(p=>p.id===(config.piProvider||'openai'))?.name||config.piProvider):config.provider==='chatgpt'?'ChatGPT':config.provider==='api'?$t('兼容视觉 API'):'Codex';
 let chatgptDiagnostic:ChatGptDiagnostic|null=null;
 $: previewAspect=prepared?.geometry?`${prepared.geometry.canvasWidth} / ${prepared.geometry.canvasHeight}`:baseSettings.ratio?`${baseSettings.ratio.width} / ${baseSettings.ratio.height}`:`${photo.width} / ${photo.height}`;
 let problem = '';
 // Free, instant suggestions rendered locally from the photo's own colours.
 let localSuggestions:FrameSuggestion[]=[],localPreviews:Record<number,string>={},showAllLocal=false,captionFamily:string|null=null;
 let suggestions: FrameSuggestion[] = [];
 let previews:Record<number,string>={};
 $: localPreviewPending=resultReceived&&suggestions.some((_,i)=>!previews[i]);
 $: generationLocked=(mode==='refine'&&resultReceived)||localPreviewPending;
 let refinementComparison:HTMLDivElement|undefined;
 let resultContainer:HTMLDivElement|undefined;
 let generationProgress:HTMLDivElement|undefined;
 let generationFeedback:HTMLDivElement|undefined;
 let creativeBrief='',hasInitialized=false;
 // No model is connected yet: a first step to take, not an error.
 let needsSetup=false;
 $: generationKind=mode==='refine'?'refine':mode==='design'?'design':imageTarget==='frame'?'image':'sticker';
 onMount(() => { dialog.showModal(); void initialize(); });
 async function initialize(draft:AiConfig|null=null) {
  const run=++initialization;
  loading=true;problem='';connectionProblem='';needsSetup=false;connectionChecking=false;chatgptReady=false;piReady=false;
  try {
   const [s,p]=await Promise.all([invoke<AiState>('get_ai_state'),invoke<AiPhoto>(mode==='refine'?'prepare_art_refinement':'prepare_ai_photo',{photoId:photo.id,settings:baseSettings})]);
   if(!alive||run!==initialization)return;
   codexDetected=!!s.codexPath;codexReady=s.codexLoggedIn;
   const base=draft||initialConfig||s.config;
   config={...base,frameDesign:{...defaultFrameDesign,...base.frameDesign,colors:[...(base.frameDesign?.colors||defaultFrameDesign.colors)]},image:{...defaultImageConfig,...base.image}};
   chatgptConnected=false;
   recommendedImageModels=s.imageModels||[];
   try{const c=await invoke<ChatGptState>('get_chatgpt_state');const a=c.accounts.find(v=>v.id===(base.chatgptAccountId||c.activeId));chatgptConnected=!!a?.connected&&!!a.planEnabled;if(a)chatgptLabel=a.label||'';}catch{/* Image routes other than ChatGPT still work. */}
   try{imageKey=await invoke<ImageKeyState>('image_key_state');}catch{imageKey=null;}
   if(!alive||run!==initialization)return;
   // ChatGPT plans can't paint through Margin, and without Codex a saved
   // OpenAI key is the image route; otherwise the setup card asks for one.
   if(config.image.provider==='chatgpt'||config.image.provider==='codex'&&!codexReady)config={...config,image:{...config.image,provider:'openai',baseUrl:imageKey?.connected&&imageKey.image?.baseUrl||config.image.baseUrl}};
   // Older style cards must not silently constrain a new photo-led request.
   if(config.frameDesign.style!=='auto'){config.frameDesign.style='auto';config.frameDesign.placement='auto';config.designDensity='auto';}
   prepared=p;
   if(mode==='design'&&!imageTask)void loadLocal(p,run);
   creativeBrief=completeFrame?config.frameDesign.notes:config.styleDirection;
   if(mode==='refine'&&!hasInitialized&&!initialConfig)creativeBrief=$t('保留当前主题，优化图案形状、大小、位置与布局，让照片成为视觉中心');
   hasInitialized=true;
   // A slow analysis-model catalog must not hide the image-generation selector.
   if(!imageTask&&(config.provider==='pi'||config.provider==='chatgpt'))void checkAnalysisConnection(config,run);
  }catch(error){if(alive&&run===initialization)problem=String(error);}finally{if(alive&&run===initialization)loading=false;}
 }
 async function loadLocal(p:AiPhoto,run:number){
  const live=()=>alive&&run===initialization;
  try{
   if(captionFamily===null)captionFamily=captionFont((await invoke<FontOption[]>('list_fonts')).map(f=>f.family));
   const list=await invoke<FrameSuggestion[]>('local_art_suggestions',{token:p.token,language:$language});
   if(!live())return;
   localSuggestions=list;localPreviews={};
   for(let i=0;i<list.length;i++){
    const r=await invoke<PreviewResult>('get_preview',{photoId:photo.id,settings:suggestionSettings(baseSettings,list[i],captionFamily)});
    if(!live())return;
    localPreviews={...localPreviews,[i]:r.dataUrl};
   }
  }catch{/* Local suggestions are a convenience; the model route still works. */}
 }
 async function checkAnalysisConnection(selected:AiConfig,run:number){
  const active=()=>alive&&run===initialization&&!imageTask;
  connectionChecking=true;
  try {
   if(selected.provider==='pi'){
    const c=await invoke<PiCatalog>('list_pi_models',{path:selected.piPath||null,provider:selected.piProvider||'openai',refresh:false});
    if(!active())return;
    piReady=c.connected&&c.models.some(m=>m.id===selected.model);
    if(!piReady){connectionProblem=$t('请在模型配置中连接账户并选择可用模型');needsSetup=true;};
   }else{
    const c=await invoke<ChatGptState>('get_chatgpt_state');if(!active())return;
    const account=c.accounts.find(a=>a.id===(selected.chatgptAccountId||c.activeId));
    chatgptLabel=account?.label||'';
    if(account?.connected&&account.planEnabled){const models=await invoke<ChatGptModel[]>('list_chatgpt_models',{accountId:account.id});if(!active())return;chatgptReady=models.some(m=>m.slug===selected.model);}
    if(!chatgptReady){connectionProblem=$t('请在模型配置中连接账户并选择可用模型');needsSetup=true;};
   }
  }catch(error){if(active())connectionProblem=String(error);}finally{if(active())connectionChecking=false;}
 }
 function syncBrief(){config.frameDesign.notes=creativeBrief;config.styleDirection=creativeBrief.trim()||$t('根据照片的内容、构图与色彩自主设计，保持清晰的视觉层次与适当留白');}
 function configure(){syncBrief();onconfigure(config,imageTask?'image':'analysis');}
 // Signing in happens on the ChatGPT pane; afterwards images use that account.
 async function changeGeneration(next:string){
  if(busy||loading||generationLocked)return;syncBrief();mode=next==='design'?'design':'image';initialMode=mode;imageTarget=next==='sticker'?'sticker':'frame';
  consent=false;reference=false;refined=false;resultReceived=false;suggestions=[];previews={};await initialize(config);await tick();if(alive)document.getElementById('generation-method')?.focus();
 }
 function useLocalCodex(){
  if(busy||generationLocked||!codexReady||!imageTask)return;
  config={...config,image:{...config.image,provider:'codex'}};
  consent=false;problem='';resultReceived=false;suggestions=[];previews={};
 }
 function stopElapsed(){if(elapsedTimer!==undefined){clearInterval(elapsedTimer);elapsedTimer=undefined;}}
 function startElapsed(){elapsedSeconds=0;stopElapsed();const started=performance.now();elapsedTimer=setInterval(()=>{elapsedSeconds=Math.floor((performance.now()-started)/1000);},1000);void tick().then(()=>{if(alive&&busy)generationProgress?.scrollIntoView({block:'nearest'});});}
 function finishGeneration(){
  stopElapsed();
  if(alive){
   if(cancelRequested){
    if(cancelledLocalPreview&&resultReceived&&suggestions.length){
     generationPhase='preview';problem=$t('本机预览已取消，生成结果仍保留，可直接重试预览。');
    }else{suggestions=[];previews={};resultReceived=false;refined=false;}
   }
   busy=false;
   if(problem)void tick().then(()=>{if(alive&&!busy)generationFeedback?.scrollIntoView({block:'nearest'});});
  }
 }
 onDestroy(()=>{alive=false;stopElapsed();if(busy&&!resultReceived)void invoke('cancel_art_frames');});
 async function cancelGeneration(){
  if(cancelRequested)return;
  cancelledLocalPreview=resultReceived&&generationPhase==='preview';
  cancelRequested=true;consent=false;
  generationPhase='cancel';
  if(!cancelledLocalPreview){needsPreparation=true;await invoke('cancel_art_frames');}
 }
 async function generate() {
  if (!prepared || !consent || busy || generationLocked || !generationReady) return;
  // Every model attempt consumes its own explicit consent. A received result
  // locks generation until its local preview is resolved (or discarded).
  consent=false;busy=true;cancelRequested=false;cancelledLocalPreview=false;resultReceived=false;refined=false;problem='';chatgptDiagnostic=null;suggestions=[];previews={};
  generationPhase='prepare';startElapsed();
  try {
   if(needsPreparation){
    const next=await invoke<AiPhoto>(mode==='refine'?'prepare_art_refinement':'prepare_ai_photo',{photoId:photo.id,settings:baseSettings});
    if(!alive||cancelRequested)return;
    prepared=next;needsPreparation=false;
   }
   syncBrief();config={...config,language:$language};
   await invoke('save_ai_config',{config});
   if(!alive||cancelRequested)return;
   generationPhase='request';
   if(imageTask){
    const result=await invoke<GeneratedArt>(completeFrame?'generate_complete_frame':'generate_handdrawn',{token:prepared.token,config,reference:completeFrame||reference,apiKey:config.image.provider==='openai'?imageApiKey:''});
    if(!alive||cancelRequested)return;
    if(completeFrame){
     suggestions=[frameSuggestion(result,prepared)];
    }else{
     suggestions=[{title:$t('手绘艺术边框'),rationale:result.summary.slice(0,200),frameColor:baseSettings.frameColor,borderPercent:baseSettings.borderPercent,decoration:baseSettings.decoration,artwork:{...baseSettings.artwork,elements:baseSettings.artwork?.elements||[],stickers:[{imagePath:result.imagePath,anchor:'bottom-left',scale:0.9,opacity:1,flipX:false}]}}];
    }
   }else{const result=await invoke<FrameSuggestion[]>('generate_art_frames',{token:prepared.token,config,apiKey:config.provider==='api'?apiKey:''});if(!alive||cancelRequested)return;suggestions=result;}
   if(!alive||cancelRequested)return;
   resultReceived=true;
   await renderSuggestions();
  } catch(error) {if(!alive||cancelRequested)return;problem=String(error);if(!imageTask&&generationPhase==='request'&&config.provider==='chatgpt'){try{chatgptDiagnostic=(await invoke<ChatGptState>('get_chatgpt_state')).diagnostic??null;}catch{/* Keep the request failure. */}}} finally {finishGeneration();}
 }
 function keyConnected(state:ImageKeyState){
  imageKey=state;config={...config,image:{...config.image,...state.image}};consent=false;problem='';
 }
 async function forgetKey(){
  if(busy)return;
  try{imageKey=await invoke<ImageKeyState>('forget_image_key');consent=false;}catch(error){problem=String(error);}
 }
 function frameSuggestion(result:GeneratedArt,p:AiPhoto):FrameSuggestion{
  const g=p.geometry;if(!g?.photoBounds)throw $t('画布信息已更新，请重新打开智能配框');const b=g.photoBounds;
  return {title:$t(mode==='refine'?'艺术边框精修':'整幅艺术边框'),rationale:result.summary.slice(0,200),frameColor:baseSettings.frameColor,borderPercent:result.borderPercent??baseSettings.borderPercent,decoration:{...baseSettings.decoration,kind:'none'},artwork:{elements:[],frameImage:{imagePath:result.imagePath,opacity:1,...(result.material?{material:true}:{}),...(result.backdrop?{backdrop:true}:{}),reference:{width:1000,height:1000,x:b.x,y:b.y,photoWidth:b.width,photoHeight:b.height}}}};
 }
 async function readyPhoto(){
  if(needsPreparation||!prepared){prepared=await invoke<AiPhoto>('prepare_ai_photo',{photoId:photo.id,settings:baseSettings});needsPreparation=false;}
  syncBrief();config={...config,language:$language};
  return prepared;
 }
 async function copyAppPrompt(){
  if(busy)return;problem='';appPromptCopied=false;
  try{const p=await readyPhoto();const text=await invoke<string>('app_material_prompt',{token:p.token,config});await navigator.clipboard.writeText(text);if(alive)appPromptCopied=true;}
  catch(error){if(alive)problem=String(error);}
 }
 async function importAppMaterial(){
  if(busy||generationLocked)return;
  const path=await open({multiple:false,directory:false,title:$t('选择在 ChatGPT 里生成的图片'),filters:[{name:$t('图片'),extensions:['png','jpg','jpeg']}]});
  if(typeof path!=='string'||!alive)return;
  busy=true;cancelRequested=false;cancelledLocalPreview=false;resultReceived=false;problem='';chatgptDiagnostic=null;suggestions=[];previews={};generationPhase='prepare';startElapsed();
  try{
   const p=await readyPhoto();
   const result=await invoke<GeneratedArt>('import_material',{token:p.token,config,path});
   if(!alive||cancelRequested)return;
   suggestions=[frameSuggestion(result,p)];resultReceived=true;
   await renderSuggestions();
  }catch(error){if(alive&&!cancelRequested)problem=String(error);}finally{finishGeneration();}
 }
 async function renderSuggestions(){
  generationPhase='preview';
  for(let i=0;i<suggestions.length;i++){
   if(previews[i])continue;
   const s=suggestions[i];const result=await invoke<PreviewResult>('get_preview',{photoId:photo.id,settings:s.artwork?.design?.id?.startsWith('art-')?suggestionSettings(baseSettings,s,captionFamily):{...baseSettings,...s,watermark:{...baseSettings.watermark,kind:'none'}}});
   if(!alive||cancelRequested)return;
   previews={...previews,[i]:result.dataUrl};
  }
  if(mode==='refine')refined=true;
  await tick();if(alive&&!cancelRequested&&(mode==='refine'||completeFrame))(mode==='refine'?refinementComparison:resultContainer)?.scrollIntoView({block:'start',behavior:window.matchMedia('(prefers-reduced-motion: reduce)').matches?'auto':'smooth'});
 }
 async function retryPreview(){
  if(busy||generationPhase!=='preview'||!suggestions.length)return;
  busy=true;cancelRequested=false;cancelledLocalPreview=false;problem='';startElapsed();
  try{await renderSuggestions();}catch(error){if(alive&&!cancelRequested)problem=String(error);}finally{finishGeneration();}
 }
 function startNewRound(){
  if(busy||mode==='refine'||!localPreviewPending)return;
  resultReceived=false;refined=false;consent=false;problem='';suggestions=[];previews={};
  generationPhase='prepare';
 }
 async function close() { if(busy) {await cancelGeneration();return;}onclose(); }
 // Plan A: the model paints a whole illustration around the print.
 const backdropStyles:{id:FrameDesign['material'];label:string}[]=[
  {id:'art-auto',label:'AI 按照片挑'},{id:'art-naturalist',label:'博物图鉴水彩'},{id:'art-print',label:'双色版画'},{id:'art-ink',label:'水墨淡彩'},
  {id:'art-collage',label:'手账拼贴'},{id:'art-poster',label:'复古旅行海报'},{id:'art-crayon',label:'蜡笔童趣'},{id:'auto',label:'只要一种材质'}];
</script>
<dialog bind:this={dialog} class="model-dialog" on:cancel|preventDefault={close} aria-labelledby="art-title">
 <header><div><h2 id="art-title">{$t(mode==='refine'?'精修边框':'AI 设计')}</h2><p>{$t(mode==='refine'?'描述想调整的地方，先看效果再应用':'从照片出发，设计一个属于它的边框')}</p></div><button class="icon-button" aria-label={busy?$t("取消模型请求"):$t('关闭 AI 设计')} on:click={close}><X size={18} /></button></header>
 <div class="model-body">
  {#if loading}<p class="model-loading"><LoaderCircle size={17} class="spin" />{$t("准备照片与本机连接…")}</p>{:else}
  <div class="analysis-photo">{#if prepared}<img src={prepared.dataUrl} width="80" height="64" alt={$t("将交给模型分析的照片缩略图")}/><div><strong>{photo.name}</strong><p>{$t(mode==='refine'?'参考原照片和当前边框，调整后先预览':'保留照片与画布比例，设计只出现在留白区域')}</p></div>{/if}</div>
  {#if mode==='refine'&&prepared?.before&&!suggestions.length}<div class="refine-before"><img src={prepared.before} alt={$t('发送给模型的当前配框预览，不含水印')}/><p>{$t(imageTask?'根据当前边框重新绘制图案形状、大小与布局；本轮会使用一次生图额度。':'可调整线条形状、图案大小与位置，重新安排布局。PNG 素材可移动、缩放和翻转。')}</p></div>{/if}
  {#if mode==='design'&&!imageTask&&localSuggestions.length}
   <section class="local-styles" aria-label={$t('按照片配色的风格')}>
    <header><h3>{$t('按这张照片配好的风格')}</h3><span>{$t('免费 · 不发送照片')}</span></header>
    <div class="local-grid">{#each (showAllLocal?localSuggestions:localSuggestions.slice(0,6)) as s,i}<article>
     <div class="local-image" style:aspect-ratio={previewAspect}>{#if localPreviews[i]}<img src={localPreviews[i]} alt={$t('{0} 的实际边框预览',{0:s.title})}/>{:else}<LoaderCircle size={15} class="spin"/>{/if}</div>
     <h4>{s.title}</h4><p>{s.rationale}</p>
     <div class="local-actions"><button class="button secondary compact" disabled={busy||!localPreviews[i]} on:click={()=>onapply(s)}>{$t('应用')}</button><button class="text-button" disabled={busy||!localPreviews[i]} on:click={()=>onsavetemplate(s)}>{$t('存为模板')}</button></div>
    </article>{/each}</div>
    {#if !showAllLocal&&localSuggestions.length>6}<button type="button" class="text-button" on:click={()=>showAllLocal=true}>{$t('显示全部 {0} 种',{0:localSuggestions.length})}</button>{/if}
   </section>
  {/if}
  <form aria-label={$t("艺术边框生成设置")} on:submit|preventDefault={generate}>
   <fieldset disabled={busy||generationLocked}><legend class="sr-only">{$t("艺术边框生成设置")}</legend>
    {#if mode !== 'refine'}
     <div class="generation-method">
      <label class="field-label" for="generation-method">{$t('生成方式')}</label>
      <select id="generation-method" value={generationKind} aria-describedby="generation-method-help" on:change={event=>changeGeneration(event.currentTarget.value)}>
       <option value="design">{$t('艺术风格 · 本机渲染')}</option>
       <option value="image">{$t('AI 插画背景 · 生图')}</option>
       <option value="sticker">{$t('独立装饰素材 · 生图')}</option>
      </select>
      <p id="generation-method-help" class="field-help">{$t(completeFrame&&config.frameDesign.material.startsWith('art-')?'AI 看懂照片后画一整幅插画，四周画满，中间留给照片；Margin 在本机把照片加白边放上去，照片本身不会被改动。':completeFrame&&config.frameDesign.material!=='none'?'生图服务只画一块装裱材质，Margin 在本机裁出照片开口，照片本身不会被改动。':imageTask?'由下方生图服务绘制图片，Margin 将图案合成到照片留白处。':'下面是按这张照片配好颜色的风格，免费、不发送照片。想要 AI 帮你挑选并起标题，再连接模型生成。')}</p>
     </div>
    {/if}
    {#if completeFrame&&mode!=='refine'}
     <fieldset class="backdrop-styles"><legend class="field-label">{$t('插画风格')}</legend>
      <div class="style-chips">{#each backdropStyles as s}<button type="button" class="style-chip" aria-pressed={config.frameDesign.material===s.id} disabled={busy} on:click={()=>{config={...config,frameDesign:{...config.frameDesign,material:s.id}};consent=false;}}>{$t(s.label)}</button>{/each}</div>
     </fieldset>
    {/if}
    <label class="field-label" for="style-direction">{$t(mode==='refine'?'这次想怎么调整？':'你的想法（可选）')}</label>
    <textarea id="style-direction" class="full-width" name="design-brief" rows="3" maxlength="1500" bind:value={creativeBrief} on:input={()=>consent=false} placeholder={$t(mode==='refine'?'例如：把主装饰移到左下，缩小图案，让交织线更舒展':'可以留空，让 AI 根据照片设计；也可以写下元素、气氛或不想要的内容')} aria-describedby="brief-help"></textarea>
    <p id="brief-help" class="field-help">{$t('无需先选风格。你的描述优先，未指定的部分交给 AI。')}</p>
    <details class="generation-options"><summary>{$t('更多选项')}</summary><div class="generation-fields">
     {#if completeFrame}<ArtDirection bind:value={config.frameDesign} oninvalidate={()=>consent=false}/>{/if}
     {#if completeFrame&&config.frameDesign.material==='none'}<label class="field-label" for="design-density">{$t('装饰密度')}</label><select id="design-density" bind:value={config.designDensity} on:change={()=>consent=false}><option value="auto">{$t('由 AI 根据照片决定')}</option><option value="simple">{$t('简约 · 少量点缀')}</option><option value="balanced">{$t('适中 · 线条与图案')}</option><option value="rich">{$t('丰富 · 更多交织与插画')}</option></select>{/if}
     {#if imageTask&&!completeFrame}<label class="model-consent"><input type="checkbox" bind:checked={reference} on:change={()=>consent=false}/><span>{$t('将上方照片作为风格参考（可选，默认不发送）')}</span></label>{/if}
    </div></details>
    {#if (!imageTask&&needsSetup)||imageNeedsSetup}
     {#if imageTask}
      <div class="setup-card key-setup" role="status"><p><strong>{$t('连接一次就能画材质')}</strong>{$t('粘贴 OpenAI API Key，Margin 会自动验证并选好图像模型，以后不用再填。')}</p><ImageKeyConnect id="panel-image-key" onconnected={keyConnected}/></div>
     {:else}
      <div class="setup-card" role="status"><p><strong>{$t('还没有连接模型')}</strong>{$t('上面的风格可以直接用。想让 AI 帮你挑选、配标题，用 ChatGPT 账号登录一次即可，无需 API Key。')}</p><button type="button" class="button primary compact" on:click={configure}>{$t(config.provider==='chatgpt'?'连接 ChatGPT':'打开模型配置')}</button></div>
     {/if}
    {:else}
    <div class="connection-summary">
     <div>
      <strong>{imageTask?(config.image.provider==='chatgpt'?$t('ChatGPT 账号'):config.image.provider==='codex'?$t('本机 Codex'):imageKeySaved?'OpenAI API':'GPT Image API'):connectionName}</strong>
      <small>{imageTask?(config.image.provider==='chatgpt'?(chatgptLabel||$t('使用 ChatGPT 套餐额度')):config.image.provider==='codex'?$t('内置生图 · 使用 Codex 登录'):imageKeySaved?$t('已连接 Key {0}',{0:imageKey?.hint||''}):config.image.model):$t(config.model||'使用默认模型')}</small>
     </div>
     <button type="button" class="text-button" disabled={busy} aria-describedby={missingImageKey?'generation-setup':undefined} on:click={configure}>{$t('更换模型')}</button>
    </div>
    {#if imageTask&&imageKeySaved}
     <div class="panel-image-model"><label class="field-label" for="panel-image-model">{$t('图像模型')}</label><select id="panel-image-model" bind:value={config.image.model} on:change={()=>consent=false}>{#each panelImageModels as m}<option value={m}>{m}</option>{/each}</select><button type="button" class="text-button" disabled={busy} on:click={forgetKey}>{$t('移除 Key')}</button></div>
    {/if}
    {#if missingImageKey}<p id="generation-setup" class="field-help" role="status">{$t('GPT Image API 需要图像 API Key。可在更换模型中选择本机 Codex 生图，或切回分析配框。')}</p><ImageKeyConnect id="panel-image-key" onconnected={keyConnected}/>{/if}
    {#if imageTask&&config.image.provider==='openai'&&codexReady}
     <button id="use-local-codex" class="button full-width" type="button" on:click={useLocalCodex}>{$t('改用本机 Codex（免 API Key）')}</button>
    {:else if chatgptImage&&!completeFrame}
     <p class="field-help" role="status">{$t('ChatGPT 账号目前用于绘制材质和整幅边框；独立装饰素材请在更换模型里选 Codex 或图像 API。')}</p>
    {:else if imageTask&&config.image.provider==='codex'}
     <p class="field-help" role="status">{$t(codexReady?'已检测到本机 Codex 登录，可直接生图。':codexDetected?'暂未确认本机 Codex 登录，请检查登录后重新打开。':'未检测到本机 Codex，请在模型配置中检查 Codex。')}</p>
    {/if}
    {#if !imageTask&&connectionChecking}<p class="field-help" role="status">{$t('正在检查分析模型连接… 可以先切换到生图。')}</p>{/if}
    <label class="model-consent"><input type="checkbox" bind:checked={consent} disabled={!generationReady}/><span>{completeFrame?$t(mode==='refine'?'同意发送照片与当前边框缩略图，生成一幅精修边框并使用 {0} 的生图额度':'同意发送这张照片的缩略图，生成一幅艺术边框并使用 {0} 的生图额度',{0:config.image.provider==='chatgpt'?$t('ChatGPT 账号'):config.image.provider==='codex'?'Codex':config.image.model+' · '+config.image.baseUrl}):imageTask&&config.image.provider==='openai'?$t('同意向 {0} 发送设计方向{1}，使用 {2} 生成一张透明图片并消耗该 API 额度',{0:config.image.baseUrl,1:reference?$t('与参考缩略图'):'',2:config.image.model}):imageTask?$t(reference?'同意发送方向与参考缩略图，生成一张图片并使用 Codex 额度':'同意只发送设计方向，生成一张图片并使用 Codex 额度'):config.provider==='pi'?$t(mode==='refine'?'同意通过 {0} 发送原图与配框缩略图，使用 {1} 调用 {2} 精修一轮':'同意通过 {0} 发送此缩略图，使用 {1} 调用 {2} 分析配框',{0:connectionName,1:$t(piProviders.find(p=>p.id===(config.piProvider||'openai'))?.billing||'订阅用量'),2:config.model}):config.provider==='chatgpt'?$t(mode==='refine'?'同意向 OpenAI 发送原图与配框缩略图，使用 {0} 的 ChatGPT 授权用量调用 {1} 精修一轮':'同意向 OpenAI 发送此缩略图，使用 {0} 的 ChatGPT 授权用量调用 {1} 分析配框',{0:chatgptLabel||$t('当前账户'),1:config.model||$t('所选模型')}):mode==='refine'?$t('同意发送原图缩略图与当前配框预览，调用模型一轮并使用所选入口的额度'):config.provider==='codex'?$t("同意将这张缩略图交给当前登录的 Codex 处理，并使用其额度"):$t("同意向 {0} 发送这张缩略图，并使用我的 API 额度", {0:config.baseUrl || '所填接口'})}</span></label>
    <button class="button primary full-width" type="submit" disabled={!consent||!prepared||busy||generationLocked||!generationReady}><WandSparkles size={15} />{$t(mode==='refine'?'精修一次':completeFrame?'生成边框':imageTask?'生成装饰素材':'让 AI 挑选三套并起标题')}</button>
    {/if}
   </fieldset>
  </form>
  {#if appRoute}
   <section class="app-route" aria-labelledby="app-route-title">
    <h3 id="app-route-title">{$t('用 ChatGPT App 生成材质')}</h3>
    <p class="field-help">{$t('没有 API Key 也可以在 ChatGPT 里画好再导入。Margin 不会发出任何请求。')}</p>
    <ol>
     <li><span>{$t('复制按这张照片配好颜色的提示词')}</span><button type="button" class="button secondary compact" disabled={busy||generationLocked} on:click={copyAppPrompt}>{$t(appPromptCopied?'已复制':'复制提示词')}</button></li>
     <li><span>{$t('粘贴到 ChatGPT 里发送，生成后保存图片')}</span></li>
     <li><span>{$t('导入那张图片，Margin 在本机裁出照片开口')}</span><button type="button" class="button secondary compact" disabled={busy||generationLocked} on:click={importAppMaterial}>{$t('导入图片')}</button></li>
    </ol>
   </section>
  {/if}
  {/if}
  {#if refined}<p class="creative-note" role="status">{$t('本轮精修完成，选择应用后可撤销。')}</p>{/if}
  {#if mode==='refine'&&suggestions.length&&prepared?.before}<div class="refine-comparison" bind:this={refinementComparison} aria-label={$t('精修前后对比')}><figure><figcaption>{$t('精修前')}</figcaption><img src={prepared.before} alt={$t('精修前的完整配框')} style:aspect-ratio={previewAspect} /></figure><figure><figcaption>{$t('精修后')}</figcaption>{#if previews[0]}<img src={previews[0]} alt={$t('精修后的完整配框')} style:aspect-ratio={previewAspect} />{:else}<div class="comparison-loading">{#if busy}<LoaderCircle size={18} class="spin"/>{$t('准备精修效果…')}{:else}{$t('预览未完成')}{/if}</div>{/if}</figure></div>{/if}
  {#if busy}<progress aria-label={$t('模型正在处理')}></progress><div class="model-loading" bind:this={generationProgress}><LoaderCircle size={17} class="spin" aria-hidden="true" /><div class="generation-progress-copy"><span role="status">{generationStatus}</span><span class="generation-elapsed" aria-hidden="true" data-elapsed-seconds={elapsedSeconds}>{$t('已等待 {0} 秒',{0:elapsedSeconds})}</span></div><button class="text-button" disabled={cancelRequested} on:click={cancelGeneration}>{$t("取消")}</button></div>{/if}
  {#if problem}<div bind:this={generationFeedback}><p class="model-problem" role="alert">{$t(problem)}</p>{#if !prepared && !loading}<button class="text-button" on:click={()=>initialize()}><RotateCcw size={13} />{$t("重新准备")}</button>{:else if !busy&&generationPhase==='preview'&&suggestions.length}<button id="retry-local-preview" type="button" class="button secondary" on:click={retryPreview}><RotateCcw size={13} />{$t('重试本机预览（不再次生图）')}</button>{#if mode!=='refine'&&localPreviewPending}<button type="button" class="text-button" on:click={startNewRound}>{$t('放弃本次结果，开启新一轮')}</button>{/if}{/if}</div>{/if}
  {#if !imageTask&&!needsSetup&&connectionProblem}<p class="model-problem" role="alert">{$t(connectionProblem)}</p><button class="text-button" on:click={configure}>{$t('在模型配置中检查连接')}</button>{/if}
  {#if problem&&!imageTask&&config.provider==='chatgpt'}<button class="text-button" on:click={configure}>{$t('在模型配置中检查连接')}</button>{/if}
  {#if problem&&chatgptDiagnostic}<details class="advanced-connection"><summary>{$t('连接诊断')}</summary><code>HTTP {chatgptDiagnostic.status} {chatgptDiagnostic.bodyShape} {chatgptDiagnostic.code||''} {chatgptDiagnostic.param||''} {chatgptDiagnostic.requestId||''}</code></details>{/if}
  {#if suggestions.length}<div class="art-suggestions" class:refine-result={mode==='refine'} class:complete-result={completeFrame} bind:this={resultContainer}>{#each suggestions as suggestion,i}<article>{#if mode!=='refine'}<div class="art-image">{#if previews[i]}<img src={previews[i]} alt={$t("{0} 的实际边框预览（不含水印）", {0:suggestion.title})}/>{:else if busy}<LoaderCircle size={17} class="spin" />{:else}<span class="field-help">{$t('预览未完成')}</span>{/if}</div>{/if}<div><h3>{suggestion.title}</h3><p>{suggestion.rationale}</p><button class="button secondary compact" disabled={busy||!previews[i]} on:click={()=>onapply(suggestion)}>{$t("应用到")} {count} {$t("张照片",{count})}</button><button class="text-button" disabled={busy||!previews[i]} on:click={()=>onsavetemplate(suggestion)}>{$t("保存为边框模板")}</button></div></article>{/each}</div>{/if}
 </div>
 <footer>{$t(imageNeedsSetup?'连接之前不会发出任何请求。':chatgptImage?'使用 ChatGPT 套餐的生图额度；取消后已发出的任务仍可能计费。没有自动重试。':imageTask&&imageKeySaved?'使用你的 OpenAI API 额度，单独计费，不占 ChatGPT 套餐；取消后仍可能计费。没有自动重试。':imageTask&&config.image.provider==='openai'?'使用所填图像 API 的额度；取消后仍可能计费。没有自动重试或切换服务。':imageTask?'使用 Codex 生图额度；取消后已发出的任务仍可能计费。没有自动重试。':'模型提供设计参数，边框在本机绘制；生成后仍可手动调整')}</footer>
</dialog>

<style>
.backdrop-styles{margin:4px 0 14px;padding:0;border:0;min-width:0;}.backdrop-styles legend{padding:0;margin-block-end:8px;}.style-chips{display:flex;flex-wrap:wrap;gap:6px;}.style-chip{padding:6px 11px;border:1px solid var(--border);border-radius:999px;background:var(--surface-soft);color:var(--ink);font-size:12px;cursor:pointer;}.style-chip[aria-pressed="true"]{border-color:var(--green);background:var(--green);color:#fff;}.style-chip:disabled{opacity:.55;cursor:default;}
.local-styles{margin-block:4px 18px;}.local-styles>header{display:flex;justify-content:space-between;align-items:baseline;gap:10px;margin-block-end:10px;}.local-styles h3{font-size:13px;font-weight:600;margin:0;}.local-styles header span{font-size:11px;color:var(--muted);}
.local-grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:10px;}@container(max-width:520px){.local-grid{grid-template-columns:repeat(2,minmax(0,1fr));}}
.local-grid article{display:grid;gap:5px;min-width:0;padding:8px;border:1px solid var(--border);border-radius:8px;background:var(--surface-soft);}.local-image{display:grid;place-items:center;max-height:150px;overflow:hidden;border-radius:4px;}.local-image img{display:block;width:100%;height:100%;object-fit:contain;}
.local-grid h4{font-size:12px;font-weight:600;margin:2px 0 0;}.local-grid p{font-size:11px;line-height:1.55;color:var(--muted);margin:0;}.local-actions{display:flex;align-items:center;gap:8px;flex-wrap:wrap;margin-top:2px;}
.setup-card.key-setup{display:block;}.setup-card.key-setup>p{margin-block-end:10px;}.panel-image-model{display:flex;align-items:end;gap:10px;margin-block:10px 4px;}.panel-image-model select{flex:1;min-width:0;}.panel-image-model .field-label{margin:0 0 6px;flex:none;align-self:center;}
.app-route{margin-block:14px 4px;padding:12px 14px;border:1px solid var(--border);border-radius:8px;font-size:12px;}.app-route h3{margin:0 0 4px;font-size:13px;font-weight:600;}.app-route ol{margin:8px 0 0;padding-inline-start:18px;display:grid;gap:8px;}.app-route li span{margin-inline-end:10px;}.app-route li{line-height:1.7;}.app-route li .button{vertical-align:middle;}
.setup-card{display:flex;align-items:center;justify-content:space-between;gap:14px;margin-block:12px;padding:12px 14px;border:1px solid var(--border);border-radius:8px;background:var(--surface-soft);font-size:12px;line-height:1.7;}.setup-card p{margin:0;}.setup-card strong{display:block;font-size:13px;}.setup-card .button{flex:none;}
.generation-method{display:grid;gap:5px;margin-block:0 16px;}
.generation-method select{width:100%;}
.generation-progress-copy{display:grid;gap:3px;flex:1;min-width:0;}
.generation-elapsed{font-size:11px;font-variant-numeric:tabular-nums;}
.sr-only{position:absolute;width:1px;height:1px;padding:0;margin:-1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap;border:0;}
.model-dialog[open]{display:grid;grid-template-rows:auto minmax(0,1fr) auto;overflow:hidden;}.model-dialog>.model-body{min-height:0;max-height:none;overscroll-behavior:contain;}
.model-body{container-type:inline-size;}.art-suggestions.complete-result article{grid-template-columns:1fr;}.art-suggestions.complete-result .art-image img{max-height:440px;}.art-suggestions.refine-result article{grid-template-columns:1fr;}.refine-comparison{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:12px;margin-block:18px;}.refine-comparison figure{margin:0;min-width:0;}.refine-comparison figcaption{font-size:12px;color:var(--muted);margin-block-end:8px;}.refine-comparison img{display:block;width:100%;max-height:360px;object-fit:contain;background:var(--surface-soft);border-radius:5px;}.comparison-loading{display:grid;place-content:center;gap:8px;min-height:150px;font-size:12px;color:var(--muted);}@container(max-width:420px){.refine-comparison{grid-template-columns:minmax(0,1fr);}}
.connection-summary{display:flex;align-items:center;justify-content:space-between;gap:12px;margin-block:18px 8px;padding:12px;background:var(--surface-soft);border:1px solid var(--border);border-radius:7px;font-size:12px;}.connection-summary small{display:block;color:var(--muted);margin-block-start:5px;overflow-wrap:anywhere;}.advanced-connection{font-size:11px;color:var(--muted);margin-block:10px;}.advanced-connection>summary{cursor:pointer;}
.creative-note{font-size:12px;line-height:1.8;background:var(--surface-soft);border-radius:7px;padding:12px;margin:10px 0;}.refine-before{display:grid;grid-template-columns:130px 1fr;gap:15px;align-items:center;margin:15px 0;}.refine-before img{width:130px;aspect-ratio:1;object-fit:contain;}.refine-before p{font-size:12px;line-height:1.8;}.model-body>progress{display:block;width:100%;height:5px;margin-top:18px;accent-color:var(--green);}

.art-image{display:grid;place-items:center;min-height:90px;background:var(--surface-soft);}.art-image img{display:block;width:100%;max-height:150px;object-fit:contain;}
textarea{font:12px/1.8 inherit;resize:vertical;min-height:72px;border:1px solid var(--border);border-radius:6px;padding:9px;background:var(--paper);color:var(--ink);}
.generation-options{border-block:1px solid var(--border);margin-block:12px;font-size:12px;}.generation-options>summary{cursor:pointer;padding-block:12px;color:var(--muted);}.generation-fields{display:grid;gap:8px;padding-block:4px 16px;}.analysis-photo{margin-block-end:16px;gap:12px;}.analysis-photo img{width:64px;height:64px;}.analysis-photo strong{font-size:13px;}.model-dialog textarea{font-family:inherit;font-size:13px;line-height:1.8;min-height:88px;}.model-dialog .connection-summary{padding:0;border:0;background:transparent;margin-block:12px;}.model-consent{margin-block:12px;}.model-dialog :is(input,textarea,select):focus-visible{outline:2px solid var(--green);outline-offset:2px;}
</style>
