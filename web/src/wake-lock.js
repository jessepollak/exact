{
// The browser ends the lock when it hides the page, so the page asks again when it is shown.
const root=/*root*/null;
let lock,asking=false,refused=false,ended=false;
function wanted(){
  return !ended&&document.visibilityState==='visible'&&[...root.querySelectorAll('[data-exact-wakelock="screen"]')].some(node=>node.checkVisibility()&&!node.closest('/*covered*/'));
}
async function settle(){
  // The end of a request settles whatever changed while it ran.
  if(asking)return;
  if(!wanted()){
    lock?.release();
    lock=null;
    refused=false;
    return;
  }
  if(refused||lock&&!lock.released)return;
  if(!navigator.wakeLock){
    refused=true;
    console.warn('wakelock: this browser cannot keep the screen on.');
    return;
  }
  asking=true;
  try{lock=await navigator.wakeLock.request('screen');}
  catch(error){
    // A page that was hidden during the request asks again when it is shown.
    refused=true;
    if(document.visibilityState==='visible')console.warn('wakelock: the browser did not keep the screen on.',error);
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
