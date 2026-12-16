const api = globalThis.browser ?? chrome;
const byId = id => document.getElementById(id);
const file = byId('file');
async function refresh(){
  try {
    const state = await api.runtime.sendMessage('status');
    byId('off').hidden = !state.paired;
    const label = state.ready ? 'Подключено. Откройте «Сайты» в Hiddify и обновите нужную вкладку.' :
      state.paired ? 'Ключ сохранён. Ожидаю Hiddify. Если связи нет, откройте приложение и проверьте файл.' : 'Браузер ещё не подключён.';
    if(byId('message').textContent !== label) byId('message').textContent = label;
  } catch { byId('message').textContent = 'Обновите страницу настроек расширения.'; }
}
byId('choose').onclick = () => file.click();
file.onchange = async () => {
  const picked = file.files[0];
  file.value = '';
  if (!picked) return;
  byId('error').textContent = '';
  try {
    if(picked.name !== 'pair.key' || picked.size !== 44) throw Error();
    const pair = await picked.text();
    if(!/^[A-Za-z0-9+/]{43}=$/.test(pair) || btoa(atob(pair)) !== pair) throw Error();
    await api.storage.local.set({pair});
    await refresh();
  } catch { byId('error').textContent = 'Не удалось сохранить ключ. Выберите исходный файл pair.key, созданный Hiddify.'; }
};
byId('off').onclick = async () => {
  await api.storage.local.remove('pair');
  byId('error').textContent = '';
  await refresh();
};
refresh();
setInterval(refresh,3000);

