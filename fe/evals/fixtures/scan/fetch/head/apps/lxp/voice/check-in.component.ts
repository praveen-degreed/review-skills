export class CheckInComponent {
  private readonly voiceFacade = inject(VoiceFacadeService);

  public ngOnDestroy(): void {
    this.stopAnyVoiceCall();
  }

  private stopAnyVoiceCall(): void {
    this.voiceFacade.stopVoiceCall(true);
  }

  public leave(): void {
    this.voiceFacade.stopVoiceCall(false);
  }
  private endCall(wasConnecting: boolean): void {
    this.voiceFacade.stopVoiceCall();
  }
}
