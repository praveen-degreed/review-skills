import { inject, Injectable, signal } from '@angular/core';
import { NgxHttpClient } from '@degreed/lxp/services';
import { NotifierService } from '@degreed/lxp/services';
import { Router } from '@angular/router';
import { ConversationApiService } from './conversation-api.service';
import { ChatComponent } from './chat.component';

@Injectable()
export class ConversationStateService {
  private readonly api = inject(ConversationApiService);
  private readonly http = inject(NgxHttpClient);
  private readonly notifier = inject(NotifierService);
  private readonly router = inject(Router);
  readonly session = signal<number | null>(null);

  save(id: number): void {
    this.api.save(id).subscribe(() => {
      this.notifier.showSuccess('Saved');
      this.router.navigate(['../']);
    });
  }

  bind(host: ChatComponent): void {
    this.session.set(host.id);
  }
}
