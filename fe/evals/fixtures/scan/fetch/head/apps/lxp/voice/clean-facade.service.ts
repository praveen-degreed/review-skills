export class CleanFacadeService {
  private readonly voice = inject(VoiceService);
  private readonly isOpen = signal(false);

  public stopVoiceCall(): void {
    const isConnecting = !this.callStarted() && this.voice.callInitiated();
    this.voice.stopConversation(isConnecting);
  }

  public startVoiceCall(): void {
    this.voice.startConversation();
  }

  public setOpen(isOpen: boolean): void {
    this.isOpen.set(false);
  }
}
