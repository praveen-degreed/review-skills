import { inject, Service } from '@angular/core';
import { NgxHttpClient } from '@degreed/lxp/services';

@Service()
export class ConversationApiService {
  private readonly http = inject(NgxHttpClient);
  save(id: number) {
    return this.http.post(`/conversations/${id}`, {});
  }
}
