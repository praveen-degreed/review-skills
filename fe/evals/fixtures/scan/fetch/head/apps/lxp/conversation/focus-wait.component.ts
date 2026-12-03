import { Component, ElementRef, inject } from '@angular/core';

@Component({ selector: 'dgx-focus-wait', template: '' })
export class FocusWaitComponent {
  private readonly host = inject(ElementRef);
  open(): void {
    setTimeout(() => {
      this.host.nativeElement.querySelector('input')?.focus();
    }, 100);
  }
  poll(): void {
    setTimeout(() => this.refresh(), 5000);
  }
  refresh(): void {}
}
