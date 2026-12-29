export async function disconnectVoice(voice,audio,cancelChat,removeConnection,emit) {
  await voice.cancel();audio.stop();cancelChat();
  const result=await removeConnection();
  if(result.status==='ok')emit('app.taiji/voice.v1',{status:'idle',connected:false,can_speak:false});
  return result;
}
