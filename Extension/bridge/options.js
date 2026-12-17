'use strict';
const field = document.querySelector('#profile');
const statusLine = document.querySelector('[role=status]');
function display(value) {
  statusLine.textContent = value ? 'Use BRAVE_PROFILE=' + value + ' brave status' : 'Use brave status';
}
chrome.storage.local.get('profile').then(({profile}) => {
  field.value = profile || '';
  field.disabled = document.querySelector('button').disabled = false;
  display(field.value);
}).catch(e => { statusLine.textContent = e.message; });
document.querySelector('form').onsubmit = async e => {
  e.preventDefault();
  try {
    await chrome.storage.local.set({profile: field.value});
    display(field.value);
    chrome.runtime.reload();
  } catch (error) { statusLine.textContent = error.message; }
};
