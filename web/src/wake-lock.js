{
// The browser ends the lock when it hides the page, so the page asks again when it is shown.
const root=/*root*/null;
let lock,asking=false,refused=false,ended=false;
function wanted(){
  return !ended&&document.visibilityState==='visible'&&[...root.querySelectorAll('[data-exact-wakelock="screen"]')].some(node=>node.checkVisibility({visibilityProperty:true})&&!node.closest('/*covered*/'));
}
async function settle(){
  const want=wanted();
  if(!want)refused=false;
  // The end of a request settles whatever changed while it ran.
  if(asking)return;
  if(!want){
    lock?.release();
    lock=null;
    return;
  }
  if(refused||lock&&!lock.released)return;
  if(!navigator.wakeLock){
    refused=true;
    console.warn('wakelock: this browser cannot keep the screen on.');
    return;
  }
  // Withdrawing the request or hiding the page clears `refused`, so a refusal that comes later is asked again.
  asking=refused=true;
  try{
    lock=await navigator.wakeLock.request('screen');
    refused=false;
  }catch(error){
    if(refused&&document.visibilityState==='visible')console.warn('wakelock: the browser did not keep the screen on.',error);
  }
  asking=false;
  settle();
}
const changes=new MutationObserver(settle);
changes.observe(root,{subtree:true,childList:true,attributeFilter:['data-exact-wakelock','class','style','hidden','inert','open','data-route-pane','data-route-top']});
document.addEventListener('visibilitychange',settle);
addEventListener('resize',settle);
root.addEventListener('toggle',settle,true);
/*added*/
settle();
}
