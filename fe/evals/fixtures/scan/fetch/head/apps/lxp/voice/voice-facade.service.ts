export class VoiceFacadeService {
  private readonly voice = inject(VoiceService);

  public stopVoiceCall(callDisconnectedBeforeConnect = false): void {
    this.voice.stopConversation(callDisconnectedBeforeConnect);
  }

  public stopAnyVoiceCall(): void {
    const isConnecting = !this.callStarted() && this.voice.callInitiated();
    this.stopVoiceCall(isConnecting);
  }
}
