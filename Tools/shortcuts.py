#!/usr/bin/env python3
"""Generate auditable Shortcuts property lists. No user data is embedded."""
import argparse
from pathlib import Path
import plistlib
from uuid import uuid4
import subprocess

base = Path(__file__).resolve().parents[1]
unsigned = base / '.build' / 'shortcuts'
signed = base / 'dist' / '快捷指令'
choices = ['工作','通勤','生活','用餐','学习','运动','娱乐','睡眠','暂停']
edges = ['离开家','到达公司','离开公司','到家']
def key():
    return str(uuid4()).upper()

def output(uid, name):
    names={'date':'Date', 'format.date':'Formatted Date','gettext':'Text','list':'List',
           'choosefromlist':'Chosen Item','documentpicker.open':'File','detect.text':'Text'}
    return {'Type':'ActionOutput','OutputUUID':uid,'OutputName':names.get(name,'Result')}

def value(ref):
    return {'Value':ref,'WFSerializationType':'WFTextTokenAttachment'}

def tokens(*parts):
    content, links = '', {}
    for part in parts:
        if isinstance(part, str):
            content += part
        else:
            offset=len(content.encode('utf-16-le'))//2
            links[f'{{{offset}, 1}}']=part
            content+='\ufffc'
    return {'WFSerializationType':'WFTextTokenString','Value':{'string':content,'attachmentsByRange':links}}

def workflow(code):
    actions=[]
    def add(name, **params):
        uid=key()
        params.update(UUID=uid)
        actions.append({'WFWorkflowActionIdentifier':'is.workflow.actions.'+name,'WFWorkflowActionParameters':params})
        return output(uid,name)
    if code == '今日':
        item=add('documentpicker.open',WFGetFilePath='Xuyu/today.txt',WFFileErrorIfNotFound=True,
                 WFShowFilePicker=False,WFFileStorageService='iCloud Drive')
        info=add('detect.text',WFInput=value(item))
        add('showresult',Text=tokens(info))
    else:
        field=code
        if code == '切换':
            rows=add('list',WFItems=choices)
            field=add('choosefromlist',WFInput=value(rows),WFChooseFromListActionPrompt='接下来做什么？',WFChooseFromListActionSelectMultiple=False)
        now=add('date',WFDateActionMode='Current Date')
        instant=add('format.date',WFDate=tokens(now),WFDateFormatStyle='Custom',
                    WFDateFormat="yyyy-MM-dd'T'HH:mm:ss.SSSXXX",WFTimeFormatStyle='None')
        line=tokens('SX1|',instant,'|',field,'\n')
        add('file.append',WFInput=line,WFFilePath='Xuyu/inbox.txt',WFAppendFileWriteMode='Append',
            WFAppendFileNewLine=True,WFFileStorageService='iCloud Drive')
        if code=='联通测试':
            add('showresult',Text='已写入测试信号。请在 Mac 的「设备」中查看收到时间，不会生成活动记录。')
        elif code not in edges:
            add('notification',WFNotificationActionTitle='须臾',WFNotificationActionBody=tokens('已记录 · ',field),WFNotificationActionSound=False)
        else:
            add('nothing')
    return {'WFWorkflowClientVersion':'4110','WFWorkflowMinimumClientVersion':900,
            'WFWorkflowMinimumClientVersionString':'900','WFWorkflowIcon':{
              'WFWorkflowIconStartColor':0x1B9AF7FF if code in edges else 0x14B8A6FF,
              'WFWorkflowIconGlyphNumber':59511 if code in edges else 59506},
            'WFWorkflowTypes':['NCWidget'],'WFWorkflowActions':actions,'WFWorkflowInputContentItemClasses':[],
            'WFWorkflowImportQuestions':[],'WFWorkflowOutputContentItemClasses':[],'WFQuickActionSurfaces':[]}

def build(code, sign, force):
    label = '须臾·'+code
    src = unsigned / (label + '.shortcut')
    target = signed / (label + '.shortcut')
    if sign and target.exists() and not force:
        print('已签名', label, flush=True)
        return
    data=workflow(code)
    src.write_bytes(plistlib.dumps(data, fmt=plistlib.FMT_BINARY))
    assert plistlib.loads(src.read_bytes())==data
    if sign:
        staging = unsigned / (label + '.signed.shortcut')
        for attempt in range(3):
            try:
                subprocess.run(['shortcuts','sign','--mode','anyone','--input',str(src),'--output',str(staging)],
                               check=True,timeout=90)
                if staging.stat().st_size<=src.stat().st_size:
                    raise RuntimeError('签名文件不完整')
                staging.replace(target)
                break
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                if attempt == 2: raise
                print('重试',label,flush=True)
    print(('签名' if sign else '生成'),label,flush=True)

if __name__=='__main__':
    command=argparse.ArgumentParser()
    command.add_argument('--sign',action='store_true')
    command.add_argument('--force',action='store_true')
    command.add_argument('--only', choices=choices+edges+['联通测试','今日','切换'])
    args=command.parse_args()
    unsigned.mkdir(parents=True,exist_ok=True)
    signed.mkdir(parents=True,exist_ok=True)
    for item in ([args.only] if args.only else ['联通测试','切换','今日']+choices+edges):
        build(item,args.sign,args.force)
