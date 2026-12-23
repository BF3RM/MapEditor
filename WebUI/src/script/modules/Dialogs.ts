import Vue from 'vue';

// The number of visible dialogs (WindowComponent). The game draws boxes and handles over the page, so the level view
// hides them while a dialog is open.
export const dialogs = Vue.observable({ open: 0 });
