// Bit 1 of `hold` opens the list at its end. Bit 2 keeps a reader who is at the end there.
const windowEnd=({port})=>port.scrollHeight-port.clientHeight;
/*start{*/
function windowStartTravel(state,signal){
  const {port}=state,listenerOptions={passive:true,signal};
  let touch, seen, intent, traveled=false;
  const clip=()=>({y:port.scrollTop,end:windowEnd(state),rows:state.next,turn:state.turn});
  const sameFrame=(before,after)=>before.end===after.end&&before.rows===after.rows&&before.turn===after.turn;
  const reachesPort=event=>{
    const across=state.across,backward=!across||state.turn!==-1;
    for(const node of event.composedPath()){
      if(node===port)return true;
      if(!(node instanceof Element))continue;
      const style=getComputedStyle(node),overflow=across?style.overflowX:style.overflowY;
      if(overflow==="visible"||overflow==="clip")continue;
      const chaining=across?style.overscrollBehaviorX:style.overscrollBehaviorY;
      if(chaining!=="auto")return false;
      if(overflow==="hidden")continue;
      if(overflow!=="auto"&&overflow!=="scroll")return false;
      const range=across?node.scrollWidth-node.clientWidth:node.scrollHeight-node.clientHeight;
      if(range<=0)continue;
      const offset=across?node.scrollLeft:node.scrollTop;
      const origin=across&&style.direction==="rtl"?-range:0;
      const boundary=backward?origin:origin+range;
      if(backward?offset>boundary:offset<boundary)return false;
    }
    return false;
  };
  // Scripted scrolling also sends trusted scroll events. Require fresh input
  // in the same range. Keyboard scrolling can begin on the second frame.
  const towardStart=event=>{
    if(traveled||!event.isTrusted)return;
    if(!reachesPort(event)){intent=undefined;return;}
    const sample=intent={...clip(),event};
    // A wheel can move the compositor before its DOM event is delivered.
    if(seen&&sameFrame(seen,sample))sample.y=Math.max(sample.y,seen.y);
    requestAnimationFrame(()=>{
      if(intent===sample)requestAnimationFrame(()=>{if(intent===sample)intent=undefined;});
    });
  };
  // Read inner headroom before the wheel can move the compositor.
  const wheel=event=>{
    const step=state.across?event.deltaX*(state.turn??1):event.deltaY;
    if(step<0)towardStart(event);
    else if(event.isTrusted)intent=undefined;
  };
  port.addEventListener("wheel",wheel,{passive:false,signal});
  port.addEventListener("keydown",event=>{
    const {target}=event;
    if(!event.isTrusted)return;
    if(!(target instanceof Element)||event.altKey||event.ctrlKey||event.metaKey||
        target.isContentEditable||target.closest("input,textarea,select,button,summary")){intent=undefined;return;}
    const {key}=event,up=state.across?key===(state.turn<0?"ArrowRight":"ArrowLeft"):
      key==="ArrowUp"||key==="PageUp"||key==="Home"||key===" "&&event.shiftKey;
    if(up)towardStart(event);
    else if(event.isTrusted)intent=undefined;
  },listenerOptions);
  const finger=({touches})=>{
    if(touches.length!==1)return;
    const {clientX,clientY}=touches[0];
    return state.across?clientX*(state.turn??1):clientY;
  };
  port.addEventListener("touchstart",event=>{
    if(event.isTrusted){touch=finger(event);intent=undefined;}
  },listenerOptions);
  port.addEventListener("touchmove",event=>{
    if(!event.isTrusted)return;
    const fingerOffset=finger(event);
    if(fingerOffset>touch)towardStart(event);
    else intent=undefined;
    touch=fingerOffset;
  },listenerOptions);
  state.startScroll=event=>{
    if(traveled||!event.isTrusted)return;
    seen=clip();
    const sample=intent;
    intent=undefined;
    traveled=!!sample&&!sample.event.defaultPrevented&&seen.end>0&&sameFrame(sample,seen)&&seen.y>=0&&seen.y<sample.y;
    if(traveled)port.removeEventListener("wheel",wheel);
  };
  state.startReady=()=>traveled||windowEnd(state)<=0&&
    (!state.measured||state.next.every(row=>state.measured(row.key)));
  state.resetStart=()=>{
    if(traveled)port.addEventListener("wheel",wheel,{passive:false,signal});
    seen=intent=undefined;traveled=false;
  };
}
/*}else{*//*}start*/
// A new offset comes from the reader, a reveal or a restored visit, unless a shorter list clamped it.
function windowMoved(state){
  // Text that replaces other text can make its field small for a moment. The larger list then clamps the offset.
  if(state.edited)return;
  const {port,hold,seenAt,seenEnd}=state,y=port.scrollTop,end=windowEnd(state);
  if(y===seenAt||y<seenAt&&end<seenEnd&&y>=end-1)return;
  state.seenAt=y;
  state.opened=true;
  // Rows can arrive between two bands, so the end that the reader saw counts too.
  /*glides{*/
  // A smooth reveal can start at the end or pass it. The reader stays there only if it rests there.
  if(state.glide)state.stays=0;else
  /*}else{*//*}glides*/state.stays=hold&2&&y>=Math.min(seenEnd??end,end)-1;
}
// Places a list that stays at its end, and returns its offset.
function windowStay(state,rows){
  const {port,rail,hold,stays,offsetAt,rowAt}=state;
  if(stays){
    const total=offsetAt(rows.length);
    if(state.publish)state.publish(total,true);else rail.style.height=total+'px';
    const end=windowEnd(state);
    // A reader who moves less than a pixel at a time stays where they are until the end moves.
    if(end!==state.seenEnd||state.edited)/*exact{*/{
      // The band that calls this has taken in the rows. The list's own `scrollTo` would start another.
      state.staying=true;
      /*}else{*//*}exact*/port.scrollTo({top:end,behavior:'instant'});/*exact{*/
      state.staying=false;
    }/*}else{*//*}exact*/
  }
  state.edited=0;
  const end=state.seenEnd=windowEnd(state),y=state.seenAt=port.scrollTop,at=y-(state.inset??0);
  if(!state.opened&&rows.length){
    const last=Math.min(rows.length,rowAt(at+port.clientHeight)+1);
    let i=rowAt(Math.max(0,at));
    while(i<last&&state.measured?.(rows[i].key)!==false)i++;
    if(i>=last){
      state.opened=true;
      state.stays=hold&2&&(stays||end<=0);
    }
  }
  if(stays)return at;
}
// A reveal wins over the end. Only a reader whom it leaves there stays, so a smooth one starts first.
function windowReveal(state,top){
  const {port}=state,y=port.scrollTop;
  state.opened=true;
  state.stays=0;
  state.seenAt=Math.abs(y-Math.max(0,Math.min(top,windowEnd(state))))>1?y:NaN;
}
// A route places its scrollers for each visit. A saved offset wins. Without one the list opens again.
function windowVisit(state,saved){
  state.seenAt=saved?NaN:0;
  if(saved)return;
  state.opened=false;
  state.seenEnd=undefined;
  state.stays=state.hold&1;
  // Even a list that opens at its start needs a band, which sees whether it has an end to follow.
  state.queue();
  if(state.stays){
    state.seenAt=state.port.scrollTop;
    return true;
  }
}
