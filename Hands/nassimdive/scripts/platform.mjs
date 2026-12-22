// One switch for everything that differs between Windows and macOS.
// NASSIMDIVE_PLATFORM lets the test suite check either side on any machine.
import {posix,win32} from 'node:path'

export const platform=process.env.NASSIMDIVE_PLATFORM || process.platform
export const mac=platform==='darwin'
export const helper=mac?'./nassimdive-mac':'./Nassimdive.exe'
export const paths=mac?posix:win32
// Shortcuts that the engine presses itself.
export const mod=mac?'cmd':'ctrl'
export const documentEnd=mac?'cmd+arrowdown':'ctrl+end'
export const closeKeys=mac?['cmd+w','cmd+q']:['alt+f4']
export const localPath=f=>typeof f==='string' && f.length<=1000 && !/[\x00-\x1f\x7f-\x9f]/.test(f) && !/[\ud800-\udfff]/u.test(f) &&
  (mac ? /^\/[^/]/.test(f) && !f.endsWith('/') : /^[a-z]:[\\/]/i.test(f) && !/["*?<>|:]/.test(f.slice(2)) && !/[\\/. ]$/.test(f))
export const isDialog=name=>name==='#32770' || mac && ['AXSheet','AXDialog'].includes(name)
// Names that models use, mapped to one short name per app.
export const aliases=mac ? [['google chrome','chrome'],['microsoft edge','msedge'],['edge','msedge'],['calc','calculator'],
  ['notepad','textedit'],['explorer','finder'],['file explorer','finder'],['settings','system settings'],['system preferences','system settings'],
  ['vscode','code'],['vs code','code'],['visual studio code','code'],['microsoft word','word'],['microsoft excel','excel'],['microsoft powerpoint','powerpoint'],
  ['brave browser','brave']] :
  [['calculator','calc'],['calculatorapp','calc'],['edge','msedge'],['microsoft edge','msedge'],['google chrome','chrome'],['file explorer','explorer']]
export const launchNames=mac ? [['chrome','Google Chrome'],['msedge','Microsoft Edge'],['calculator','Calculator'],['textedit','TextEdit'],
  ['finder','Finder'],['code','Visual Studio Code'],['word','Microsoft Word'],['excel','Microsoft Excel'],['powerpoint','Microsoft PowerPoint'],['brave','Brave Browser']] :
  [['calc','calc.exe'],['msedge','msedge.exe'],['chrome','chrome.exe'],['explorer','explorer.exe'],['notepad','notepad.exe']]
// Parts of the controller that still depend on Windows. Refuse before any input.
export const windowsOnlyOps=new Set(mac?['picker','menu','mark','peek','observe','controls','use','open','look','sequence']:[])
