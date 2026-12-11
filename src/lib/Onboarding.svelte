<script lang="ts">
  // First-run guide: a short walk through Margin's workflow, shown once and reopened from the header.
  import {onMount} from 'svelte';
  import {X,ImagePlus,Frame,Type,Layers,Download,Aperture,ChevronLeft,ChevronRight} from '@lucide/svelte';
  import {t} from './i18n';
  export let onclose:()=>void;

  const steps=[
    {icon:Frame,title:'欢迎使用 Margin',body:'给照片加边框和个人水印。所有处理都在这台电脑上完成，原片不会被改动。'},
    {icon:ImagePlus,title:'导入照片',body:'把一组照片拖进窗口任意位置，或点右上角“导入照片”。支持 JPG、PNG、HEIC。'},
    {icon:Aperture,title:'从 Lightroom Classic 过来',body:'在 Lightroom 里选好照片，“文件 > 导出”顶部选“Margin 加框”，点导出。照片会按当前修图直接出现在这里，接着编辑就行。'},
    {icon:Frame,title:'挑一个边框',body:'右侧“边框”页的“快速试框”点一下就能看到效果，“全部模板”里还有更多。边框宽度、颜色和画幅比例都可以细调。'},
    {icon:Type,title:'加上水印',body:'切到“水印”页，可以用文字、相机参数或 PNG 图片做水印，位置和大小随意摆。'},
    {icon:Layers,title:'一起调，或单独调',body:'“共享设置”对所有照片生效；选“仅这张”只改当前照片。底部照片栏可以按住 Shift 或 ⌘ 多选。'},
    {icon:Download,title:'导出',body:'右下角“导出选中”，确认格式和保存位置就开始。随时可以点右上角的问号再看一遍这份引导。'},
  ];
  let dialog:HTMLDialogElement,primary:HTMLButtonElement;
  let index=0;
  $: step=steps[index];
  $: last=index===steps.length-1;
  onMount(()=>{dialog.showModal();primary?.focus();});
  function close(){dialog.close();}
  function next(){if(last)close();else index+=1;}
  function back(){if(index>0)index-=1;}
  function key(event:KeyboardEvent){
    if(event.key==='ArrowRight'){event.preventDefault();next();}
    else if(event.key==='ArrowLeft'){event.preventDefault();back();}
  }
</script>

<dialog bind:this={dialog} class="onboarding" aria-labelledby="onboarding-title" aria-describedby="onboarding-body" on:close={onclose} on:keydown={key}>
  <header>
    <span class="onboarding-count">{index+1} / {steps.length}</span>
    <button type="button" class="icon-button" aria-label={$t('关闭引导')} on:click={close}><X size={17}/></button>
  </header>
  <div class="onboarding-body">
    {#key index}
      <div class="onboarding-icon" aria-hidden="true"><svelte:component this={step.icon} size={28} strokeWidth={1.4}/></div>
      <h2 id="onboarding-title">{$t(step.title)}</h2>
      <p id="onboarding-body">{$t(step.body)}</p>
    {/key}
  </div>
  <div class="onboarding-dots" role="tablist" aria-label={$t('引导步骤')}>
    {#each steps as item,position}
      <button type="button" role="tab" aria-selected={position===index} aria-label={$t(item.title)} class:active={position===index} on:click={()=>index=position}></button>
    {/each}
  </div>
  <footer>
    {#if last}<span></span>{:else}<button type="button" class="text-button" on:click={close}>{$t('跳过')}</button>{/if}
    <div class="onboarding-nav">
      {#if index>0}<button type="button" class="button secondary" on:click={back}><ChevronLeft size={15}/>{$t('上一步')}</button>{/if}
      <button type="button" class="button primary" bind:this={primary} on:click={next}>{$t(last?'开始使用':'下一步')}{#if !last}<ChevronRight size={15}/>{/if}</button>
    </div>
  </footer>
</dialog>

<style>
  .onboarding { inline-size: min(440px, calc(100vw - 48px)); padding: 0; border: 1px solid var(--border); border-radius: 12px; background: var(--surface); color: var(--ink); box-shadow: 0 18px 70px #0000003d; }
  .onboarding[open] { display: flex; flex-direction: column; }
  .onboarding > header { display: flex; align-items: center; justify-content: space-between; padding: 14px 14px 0 22px; }
  .onboarding-count { font-size: 11px; color: var(--muted); font-variant-numeric: tabular-nums; }
  .onboarding-body { padding: 18px 28px 6px; min-block-size: 170px; text-align: center; }
  .onboarding-icon { display: grid; place-items: center; inline-size: 60px; block-size: 60px; margin: 0 auto 16px; border: 1px solid var(--border); border-radius: 50%; color: var(--green); background: var(--surface-soft); }
  .onboarding h2 { font-size: 17px; font-weight: 600; }
  .onboarding p { margin-block-start: 10px; font-size: 13px; line-height: 1.65; color: var(--muted); }
  .onboarding-dots { display: flex; justify-content: center; gap: 7px; padding: 12px 0 4px; }
  .onboarding-dots button { inline-size: 7px; block-size: 7px; padding: 0; border: 0; border-radius: 50%; background: var(--border); cursor: pointer; transition: inline-size .15s ease, background .15s ease; }
  .onboarding-dots button.active { inline-size: 18px; border-radius: 4px; background: var(--green); }
  .onboarding > footer { display: flex; align-items: center; justify-content: space-between; gap: 12px; padding: 14px 18px 16px 22px; }
  .onboarding-nav { display: flex; gap: 8px; }
  .onboarding-nav :global(.button) { display: inline-flex; align-items: center; gap: 4px; }
  @media (prefers-reduced-motion: reduce) { .onboarding-dots button { transition: none; } }
</style>
