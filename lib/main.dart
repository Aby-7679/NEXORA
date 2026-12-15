import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:uuid/uuid.dart';

const purple=Color(0xFF9B7BFF), cyan=Color(0xFF42C9D6), teal=Color(0xFF65D8BC);
const bg=Color(0xFF0B0E16), panel=Color(0xFF151C2D), muted=Color(0xFF9AA7C0);
const uuid=Uuid();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db=NexoraDb(); await db.init();
  final reminders=ReminderService(); await reminders.init();
  runApp(NexoraApp(db:db, reminders:reminders));
}

class NexoraDb {
  Database? _db;
  Database get db=>_db!;
  Future<void> init() async {
    final base=await getDatabasesPath();
    _db=await openDatabase(p.join(base,'nexora.db'),version:1,onCreate:(d,v) async {
      await d.execute("""CREATE TABLE records(
        id TEXT PRIMARY KEY, kind TEXT NOT NULL, title TEXT NOT NULL,
        subject TEXT, description TEXT, location TEXT, startAt TEXT, endAt TEXT,
        dueAt TEXT, priority TEXT DEFAULT 'Medium', status TEXT DEFAULT 'Pending',
        repeatRule TEXT, completed INTEGER DEFAULT 0, createdAt TEXT NOT NULL,
        updatedAt TEXT NOT NULL, extra TEXT)""");
      await d.execute("CREATE INDEX records_kind ON records(kind)");
      await d.execute("""CREATE TABLE sessions(
        id TEXT PRIMARY KEY, subject TEXT, startedAt TEXT NOT NULL,
        durationMinutes INTEGER NOT NULL, note TEXT)""");
    });
  }
  Future<List<Map<String,dynamic>>> all(String kind)=>db.query('records',where:'kind=?',whereArgs:[kind],orderBy:'COALESCE(dueAt,startAt,createdAt)');
  Future<List<Map<String,dynamic>>> allRecords()=>db.query('records');
  Future<void> save(Map<String,dynamic> r) async {
    final now=DateTime.now().toIso8601String();
    r['createdAt']??=now; r['updatedAt']=now;
    await db.insert('records',r,conflictAlgorithm:ConflictAlgorithm.replace);
  }
  Future<void> remove(String id)=>db.delete('records',where:'id=?',whereArgs:[id]);
  Future<void> toggle(Map<String,dynamic> r)=>db.update('records',{
    'completed':r['completed']==1?0:1,
    'status':r['completed']==1?'Pending':'Completed',
    'updatedAt':DateTime.now().toIso8601String()
  },where:'id=?',whereArgs:[r['id']]);
  Future<void> addSession(String subject,int minutes,String note)=>db.insert('sessions',{
    'id':uuid.v4(),'subject':subject,'startedAt':DateTime.now().toIso8601String(),
    'durationMinutes':minutes,'note':note});
  Future<List<Map<String,dynamic>>> sessions()=>db.query('sessions',orderBy:'startedAt DESC');
  Future<int> totalMinutes() async {
    final r=await db.rawQuery('SELECT SUM(durationMinutes) total FROM sessions');
    return (r.first['total'] as int?)??0;
  }
  Future<String> exportBackup() async=>const JsonEncoder.withIndent('  ').convert({
    'format':'nexora-backup-v1','records':await allRecords(),'sessions':await sessions(),
    'exportedAt':DateTime.now().toIso8601String()});
  Future<void> importBackup(String raw) async {
    final data=jsonDecode(raw) as Map<String,dynamic>;
    if(data['format']!='nexora-backup-v1') throw const FormatException('Unsupported backup file');
    await db.transaction((txn) async {
      for(final r in (data['records'] as List)) {
        await txn.insert('records',Map<String,dynamic>.from(r),conflictAlgorithm:ConflictAlgorithm.replace);
      }
      for(final s in (data['sessions'] as List)) {
        await txn.insert('sessions',Map<String,dynamic>.from(s),conflictAlgorithm:ConflictAlgorithm.replace);
      }
    });
  }
  Future<void> clear() async {await db.delete('records');await db.delete('sessions');}
}

class ReminderService {
  final plugin=FlutterLocalNotificationsPlugin();
  Future<void> init() async {
    tzdata.initializeTimeZones();
    try {
  final zone = await FlutterTimezone.getLocalTimezone();
  tz.setLocalLocation(tz.getLocation(zone));
} catch (_) {
  tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
}
    await plugin.initialize(const InitializationSettings(android:AndroidInitializationSettings('@mipmap/ic_launcher')));
    final a=plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await a?.requestNotificationsPermission();
    await a?.createNotificationChannel(const AndroidNotificationChannel('nexora','NEXORA reminders',
      description:'Study, class and assignment reminders',importance:Importance.high));
  }
  
Future<void> schedule(
  String id,
  String title,
  String body,
  DateTime at,
) async {
  if (!at.isAfter(DateTime.now())) return;

  await plugin.zonedSchedule(
    id.hashCode & 0x7fffffff,
    title,
    body,
    tz.TZDateTime.from(at, tz.local),
    const NotificationDetails(
      android: AndroidNotificationDetails(
        'nexora',
        'NEXORA reminders',
        channelDescription: 'Student reminders',
        importance: Importance.high,
        priority: Priority.high,
      ),
    ),
    androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    uiLocalNotificationDateInterpretation:
        UILocalNotificationDateInterpretation.absoluteTime,
    payload: id,
  );
}

  Future<void> cancel(String id)=>plugin.cancel(id.hashCode&0x7fffffff);
  Future<void> cancelAll()=>plugin.cancelAll();
}

class NexoraApp extends StatefulWidget {
  const NexoraApp({super.key,required this.db,required this.reminders});
  final NexoraDb db;final ReminderService reminders;
  @override State<NexoraApp> createState()=>_NexoraAppState();
}
class _NexoraAppState extends State<NexoraApp> {
  bool light=false;
  @override void initState(){super.initState();SharedPreferences.getInstance().then((p){if(mounted)setState(()=>light=p.getBool('light')??false);});}
  Future<void> theme(bool v)async{setState(()=>light=v);final p=await SharedPreferences.getInstance();await p.setBool('light',v);}
  @override Widget build(BuildContext context){
    final scheme=ColorScheme.fromSeed(seedColor:purple,brightness:light?Brightness.light:Brightness.dark);
    return MaterialApp(title:'NEXORA',debugShowCheckedModeBanner:false,theme:ThemeData(
      useMaterial3:true,colorScheme:scheme,scaffoldBackgroundColor:light?const Color(0xFFF5F6FB):bg,
      cardTheme:CardThemeData(color:light?Colors.white:panel,elevation:0,
        shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(18))),
      appBarTheme:const AppBarTheme(surfaceTintColor:Colors.transparent),
      inputDecorationTheme:InputDecorationTheme(filled:true,fillColor:light?const Color(0xFFF0F1F7):const Color(0xFF1B2335),
        border:OutlineInputBorder(borderRadius:BorderRadius.circular(13),borderSide:BorderSide.none))),
      home:Shell(db:widget.db,reminders:widget.reminders,light:light,onTheme:theme));
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key,required this.db,required this.reminders,required this.light,required this.onTheme});
  final NexoraDb db;final ReminderService reminders;final bool light;final ValueChanged<bool> onTheme;
  @override State<Shell> createState()=>_ShellState();
}
class _ShellState extends State<Shell>{
  int index=0;
  @override Widget build(BuildContext context){
    final pages=[
      Dashboard(db:widget.db,onGo:(i)=>setState(()=>index=i)),
      Planner(db:widget.db,reminders:widget.reminders),
      TaskPage(db:widget.db,reminders:widget.reminders),
      Assistant(db:widget.db),
      SettingsPage(db:widget.db,reminders:widget.reminders,light:widget.light,onTheme:widget.onTheme),
    ];
    return Scaffold(body:SafeArea(child:IndexedStack(index:index,children:pages)),
      bottomNavigationBar:NavigationBar(selectedIndex:index,onDestinationSelected:(v)=>setState(()=>index=v),
        destinations:const [
          NavigationDestination(icon:Icon(Icons.home_rounded),label:'Home'),
          NavigationDestination(icon:Icon(Icons.calendar_month),label:'Planner'),
          NavigationDestination(icon:Icon(Icons.task_alt),label:'Tasks'),
          NavigationDestination(icon:Icon(Icons.auto_awesome),label:'AI'),
          NavigationDestination(icon:Icon(Icons.person_outline),label:'Profile'),
        ]));
  }
}

DateTime? dateOf(dynamic x)=>x==null?null:DateTime.tryParse(x.toString());
bool sameDay(DateTime? a,DateTime b)=>a!=null&&a.year==b.year&&a.month==b.month&&a.day==b.day;
String remaining(dynamic x){final d=dateOf(x);if(d==null)return 'No date';final n=d.difference(DateTime.now()).inDays;
  if(n<0)return 'Overdue';if(n==0)return 'Today';if(n==1)return 'Tomorrow';return '$n days left';}

class Dashboard extends StatefulWidget {
  const Dashboard({super.key,required this.db,required this.onGo});
  final NexoraDb db;final ValueChanged<int> onGo;
  @override State<Dashboard> createState()=>_DashboardState();
}
class _DashboardState extends State<Dashboard>{
  List<Map<String,dynamic>> tasks=[],classes=[],exams=[],reminders=[];int minutes=0;
  @override void initState(){super.initState();load();}
  Future<void> load()async{
    tasks=await widget.db.all('task');classes=await widget.db.all('class');
    exams=await widget.db.all('exam');reminders=await widget.db.all('reminder');
    minutes=await widget.db.totalMinutes();if(mounted)setState((){});
  }
  @override Widget build(BuildContext context){
    final now=DateTime.now();final pending=tasks.where((r)=>r['completed']!=1).length;
    final today=classes.where((r)=>sameDay(dateOf(r['startAt']),now)).toList();
    final exam=exams.where((r)=>dateOf(r['dueAt'])?.isAfter(now)??false).toList();
    exam.sort((a,b)=>a['dueAt'].compareTo(b['dueAt']));
    final greet=now.hour<12?'Good morning':now.hour<17?'Good afternoon':'Good evening';
    return RefreshIndicator(onRefresh:load,child:ListView(padding:const EdgeInsets.all(18),children:[
      Row(children:[const Icon(Icons.auto_awesome,color:purple,size:30),const SizedBox(width:10),
        const Text('NEXORA',style:TextStyle(fontWeight:FontWeight.w900,letterSpacing:2,fontSize:18)),
        const Spacer(),IconButton(onPressed:load,icon:const Icon(Icons.refresh))]),
      const SizedBox(height:25),Text(DateFormat('EEEE, d MMMM yyyy').format(now).toUpperCase(),
        style:const TextStyle(color:muted,fontSize:11,letterSpacing:1.2)),
      const SizedBox(height:8),Text('$greet!',style:const TextStyle(fontSize:29,fontWeight:FontWeight.w900)),
      const Text('Your day, organized intelligently.',style:TextStyle(color:muted)),
      const SizedBox(height:18),
      Row(children:[Expanded(child:Metric(value:'$pending',label:'Pending tasks',icon:Icons.task_alt,color:cyan)),
        const SizedBox(width:10),Expanded(child:Metric(value:'${(minutes/60).toStringAsFixed(1)}h',label:'Study time',icon:Icons.timer,color:teal))]),
      const SizedBox(height:10),
      Row(children:[Expanded(child:Metric(value:'${today.length}',label:"Today's classes",icon:Icons.school,color:purple)),
        const SizedBox(width:10),Expanded(child:Metric(value:'${reminders.where((r)=>r['completed']!=1).length}',label:'Reminders',icon:Icons.notifications,color:cyan))]),
      Section(title:"Today's timetable",action:'Planner',tap:()=>widget.onGo(1)),
      if(today.isEmpty)const Hint(text:'No classes added for today.')
      else ...today.map((r)=>RecordTile(row:r,db:widget.db,refresh:load)),
      Section(title:'Upcoming exams',action:'Planner',tap:()=>widget.onGo(1)),
      if(exam.isEmpty)const Hint(text:'Add your examination dates to see countdowns.')
      else ...exam.take(2).map((r)=>Card(child:ListTile(leading:const Icon(Icons.school,color:purple),
        title:Text(r['title']),subtitle:Text('${r['subject']??''} · ${remaining(r['dueAt'])}')))),
      Section(title:'Your tasks',action:'See all',tap:()=>widget.onGo(2)),
      if(tasks.where((r)=>r['completed']!=1).isEmpty)const Hint(text:'You are all caught up.')
      else ...tasks.where((r)=>r['completed']!=1).take(4).map((r)=>RecordTile(row:r,db:widget.db,refresh:load)),
      Card(child:ListTile(leading:const Icon(Icons.timer_outlined,color:teal),title:const Text('Start a focus session'),
        subtitle:const Text('Pomodoro timer and study tracking'),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>FocusPage(db:widget.db))).then((_)=>load()))),
    ]));
  }
}
class Metric extends StatelessWidget{
  const Metric({super.key,required this.value,required this.label,required this.icon,required this.color});
  final String value,label;final IconData icon;final Color color;
  @override Widget build(BuildContext context)=>Card(child:Padding(padding:const EdgeInsets.all(15),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Icon(icon,color:color),const SizedBox(height:8),Text(value,style:const TextStyle(fontSize:25,fontWeight:FontWeight.w900)),
    Text(label,style:const TextStyle(color:muted,fontSize:11))])));
}
class Section extends StatelessWidget{
  const Section({super.key,required this.title,required this.action,required this.tap});
  final String title,action;final VoidCallback tap;
  @override Widget build(BuildContext context)=>Padding(padding:const EdgeInsets.fromLTRB(2,14,2,8),child:Row(children:[
    Text(title,style:const TextStyle(fontSize:16,fontWeight:FontWeight.w800)),const Spacer(),TextButton(onPressed:tap,child:Text(action))]));
}
class Hint extends StatelessWidget{
  const Hint({super.key,required this.text});final String text;
  @override Widget build(BuildContext context)=>Card(child:Padding(padding:const EdgeInsets.all(16),child:Text(text,style:const TextStyle(color:muted))));
}

class Planner extends StatefulWidget{
  const Planner({super.key,required this.db,required this.reminders});final NexoraDb db;final ReminderService reminders;
  @override State<Planner> createState()=>_PlannerState();
}
class _PlannerState extends State<Planner> with SingleTickerProviderStateMixin{
  final kinds=['class','exam','subject','chapter','reminder','assignment','note'];
  late TabController controller;
  @override void initState(){super.initState();controller=TabController(length:kinds.length,vsync:this);}
  @override void dispose(){controller.dispose();super.dispose();}
  String label(String k)=>{'class':'Timetable','exam':'Exams','subject':'Subjects','chapter':'Topics','reminder':'Reminders','assignment':'Assignments','note':'Notes'}[k]!;
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Planner',style:TextStyle(fontWeight:FontWeight.w900)),
    bottom:TabBar(controller:controller,isScrollable:true,tabs:kinds.map((k)=>Tab(text:label(k))).toList())),
    floatingActionButton:FloatingActionButton.extended(onPressed:()=>editRecord(context,widget.db,widget.reminders,kinds[controller.index]).then((_)=>setState((){})),
      icon:const Icon(Icons.add),label:const Text('Add')),
    body:TabBarView(controller:controller,children:kinds.map((k)=>Records(db:widget.db,reminders:widget.reminders,kind:k)).toList()));
}
class TaskPage extends StatelessWidget{
  const TaskPage({super.key,required this.db,required this.reminders});final NexoraDb db;final ReminderService reminders;
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Tasks & assignments',style:TextStyle(fontWeight:FontWeight.w900))),
    floatingActionButton:FloatingActionButton.extended(onPressed:()=>editRecord(context,db,reminders,'task'),
      icon:const Icon(Icons.add),label:const Text('New task')),
    body:Records(db:db,reminders:reminders,kind:'task'));
}
class Records extends StatefulWidget{
  const Records({super.key,required this.db,required this.reminders,required this.kind});
  final NexoraDb db;final ReminderService reminders;final String kind;
  @override State<Records> createState()=>_RecordsState();
}
class _RecordsState extends State<Records>{
  List<Map<String,dynamic>> rows=[];bool busy=true;
  @override void initState(){super.initState();load();}
  @override void didUpdateWidget(covariant Records old){super.didUpdateWidget(old);if(old.kind!=widget.kind)load();}
  Future<void> load()async{setState(()=>busy=true);rows=await widget.db.all(widget.kind);if(mounted)setState(()=>busy=false);}
  @override Widget build(BuildContext context){
    if(busy)return const Center(child:CircularProgressIndicator());
    if(rows.isEmpty)return EmptyPage(title:'Nothing here yet',subtitle:'Add your first ${widget.kind}.');
    return RefreshIndicator(onRefresh:load,child:ListView.builder(padding:const EdgeInsets.fromLTRB(12,8,12,90),
      itemCount:rows.length,itemBuilder:(ctx,i)=>RecordTile(row:rows[i],db:widget.db,refresh:load,
        edit:()=>editRecord(context,widget.db,widget.reminders,widget.kind,old:rows[i]).then((_)=>load()))));
  }
}

class RecordTile extends StatelessWidget{
  const RecordTile({super.key,required this.row,required this.db,required this.refresh,this.edit});
  final Map<String,dynamic> row;final NexoraDb db;final VoidCallback refresh;final VoidCallback? edit;
  @override Widget build(BuildContext context){
    final kind=row['kind'];final checked=row['completed']==1;
    final dt=dateOf(row['dueAt']??row['startAt']);
    final checkable=['task','assignment','chapter','reminder'].contains(kind);
    final icon={'class':Icons.school_outlined,'exam':Icons.assignment_outlined,'subject':Icons.menu_book_outlined,
      'chapter':Icons.topic_outlined,'note':Icons.sticky_note_2_outlined}[kind]??Icons.circle_outlined;
    return Card(child:ListTile(
      leading:checkable?Checkbox(value:checked,onChanged:(_)=>_toggle()):Icon(icon,color:purple),
      title:Text(row['title'],style:TextStyle(fontWeight:FontWeight.w700,decoration:checked?TextDecoration.lineThrough:null)),
      subtitle:Text([
        if((row['subject']??'').toString().isNotEmpty)row['subject'],
        if((row['location']??'').toString().isNotEmpty)row['location'],
        if(dt!=null)DateFormat('EEE, d MMM · h:mm a').format(dt),
        if((row['priority']??'Medium')!='Medium')'${row['priority']} priority',
      ].join(' · '),maxLines:2,overflow:TextOverflow.ellipsis),
      trailing:PopupMenuButton<String>(onSelected:(v)=>v=='edit'?edit?.call():_delete(context),
        itemBuilder:(_)=>[if(edit!=null)const PopupMenuItem(value:'edit',child:Text('Edit')),const PopupMenuItem(value:'delete',child:Text('Delete'))]),
      onTap:edit,
    ));
  }
  Future<void> _toggle()async{await db.toggle(row);refresh();}
  Future<void> _delete(BuildContext context)async{
    final yes=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Delete item?'),
      content:Text('Delete "${row['title']}"?'),actions:[
        TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Delete'))]));
    if(yes==true){await db.remove(row['id']);refresh();}
  }
}

Future<void> editRecord(BuildContext context,NexoraDb db,ReminderService notify,String kind,{Map<String,dynamic>? old})async{
  final title=TextEditingController(text:old?['title']??'');
  final subject=TextEditingController(text:old?['subject']??'');
  final detail=TextEditingController(text:old?['description']??'');
  final place=TextEditingController(text:old?['location']??'');
  DateTime? date=dateOf(old?['dueAt']??old?['startAt']);DateTime? end=dateOf(old?['endAt']);
  String priority=old?['priority']??'Medium',repeat=old?['repeatRule']??'None';
  final dateNeeded=['class','exam','reminder','assignment','task'].contains(kind);
  final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,set)=>AlertDialog(
    title:Text('${old==null?'Add':'Edit'} $kind'),
    content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      TextField(controller:title,decoration:const InputDecoration(labelText:'Title *')),
      if(['class','exam','assignment','chapter','note'].contains(kind))...[
        const SizedBox(height:9),TextField(controller:subject,decoration:const InputDecoration(labelText:'Subject / course'))],
      if(kind=='class')...[
        const SizedBox(height:9),TextField(controller:place,decoration:const InputDecoration(labelText:'Faculty / room'))],
      if(['task','assignment','reminder','exam','chapter','note'].contains(kind))...[
        const SizedBox(height:9),TextField(controller:detail,maxLines:3,decoration:const InputDecoration(labelText:'Description / details'))],
      if(dateNeeded)...[
        const SizedBox(height:9),OutlinedButton.icon(icon:const Icon(Icons.event),label:Text(date==null?'Choose date & time':DateFormat('EEE, d MMM · h:mm a').format(date!)),
          onPressed:()async{final d=await showDatePicker(context:c,initialDate:date??DateTime.now(),firstDate:DateTime(2020),lastDate:DateTime(2100));
            if(d==null)return;final t=await showTimePicker(context:c,initialTime:TimeOfDay.fromDateTime(date??DateTime.now()));
            set(()=>date=DateTime(d.year,d.month,d.day,t?.hour??9,t?.minute??0));})],
      if(kind=='class')OutlinedButton.icon(icon:const Icon(Icons.schedule),label:Text(end==null?'Set end time':'Ends ${DateFormat('h:mm a').format(end!)}'),
        onPressed:()async{final t=await showTimePicker(context:c,initialTime:TimeOfDay.fromDateTime(end??DateTime.now().add(const Duration(hours:1))));
          if(t!=null)set(()=>end=DateTime(date?.year??DateTime.now().year,date?.month??DateTime.now().month,date?.day??DateTime.now().day,t.hour,t.minute));}),
      if(['task','assignment','reminder','exam'].contains(kind))DropdownButtonFormField<String>(value:priority,decoration:const InputDecoration(labelText:'Priority'),
        items:['Low','Medium','High'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v)=>set(()=>priority=v??'Medium')),
      if(kind=='reminder')DropdownButtonFormField<String>(value:repeat,decoration:const InputDecoration(labelText:'Repeat'),
        items:['None','Daily','Weekly','Monthly'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v)=>set(()=>repeat=v??'None')),
    ])),
    actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),
      FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Save'))])));
  if(ok==true&&title.text.trim().isNotEmpty){
    final id=old?['id']??uuid.v4();
    await db.save({'id':id,'kind':kind,'title':title.text.trim(),'subject':subject.text.trim(),
      'description':detail.text.trim(),'location':place.text.trim(),
      'startAt':kind=='class'?date?.toIso8601String():old?['startAt'],
      'endAt':end?.toIso8601String(),'dueAt':dateNeeded?date?.toIso8601String():old?['dueAt'],
      'priority':priority,'status':old?['status']??'Pending','repeatRule':repeat,
      'completed':old?['completed']??0,'createdAt':old?['createdAt']});
    if(kind=='reminder'&&date!=null)await notify.schedule(id,title.text.trim(),detail.text.trim().isEmpty?'NEXORA reminder':detail.text.trim(),date!);
    if(kind=='class'&&date!=null)await notify.schedule('$id-class','Class in 10 minutes: ${title.text.trim()}',subject.text.trim(),date!.subtract(const Duration(minutes:10)));
    if(kind=='assignment'&&date!=null)await notify.schedule('$id-deadline','Assignment deadline: ${title.text.trim()}','Due in one hour',date!.subtract(const Duration(hours:1)));
  }
  title.dispose();subject.dispose();detail.dispose();place.dispose();
}

class Assistant extends StatefulWidget{
  const Assistant({super.key,required this.db});final NexoraDb db;
  @override State<Assistant> createState()=>_AssistantState();
}
class _AssistantState extends State<Assistant>{
  final input=TextEditingController();
  final messages=<Map<String,String>>[{'role':'ai','text':'Hi! I can look up pending tasks, study time and today/tomorrow classes, or add a simple task. Try “show my pending tasks”.'}];
  bool busy=false;
  Future<void> send()async{
    final q=input.text.trim();if(q.isEmpty)return;input.clear();setState(()=>messages.add({'role':'user','text':q}));
    setState(()=>busy=true);final reply=await OfflineAssistant(widget.db).answer(q);
    if(mounted)setState((){messages.add({'role':'ai','text':reply});busy=false;});
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('NEXORA AI',style:TextStyle(fontWeight:FontWeight.w900))),
    body:Column(children:[
      Expanded(child:ListView.builder(padding:const EdgeInsets.all(14),itemCount:messages.length,itemBuilder:(c,i){
        final m=messages[i];final user=m['role']=='user';return Align(alignment:user?Alignment.centerRight:Alignment.centerLeft,
          child:Container(constraints:const BoxConstraints(maxWidth:310),margin:const EdgeInsets.only(bottom:10),
            padding:const EdgeInsets.all(14),decoration:BoxDecoration(color:user?const Color(0xFF30264F):panel,borderRadius:BorderRadius.circular(18)),
            child:Text(m['text']!)));})),
      if(busy)const LinearProgressIndicator(),
      SafeArea(top:false,child:Padding(padding:const EdgeInsets.all(10),child:Row(children:[
        Expanded(child:TextField(controller:input,onSubmitted:(_)=>send(),decoration:const InputDecoration(hintText:'Ask NEXORA...'))),
        IconButton.filled(onPressed:busy?null:send,icon:const Icon(Icons.send)),
      ]))),
    ]));
}
class OfflineAssistant{
  OfflineAssistant(this.db);final NexoraDb db;
  Future<String> answer(String raw)async{
    final s=raw.toLowerCase();
    if(s.contains('pending task')||s.contains('show my tasks')){
      final r=(await db.all('task')).where((x)=>x['completed']!=1).toList();
      return r.isEmpty?'You have no pending tasks.':r.take(15).map((x)=>'• ${x['title']} ${x['dueAt']==null?'':'— ${remaining(x['dueAt'])}'}').join('\n');
    }
    if(s.contains('study time')||s.contains('how much time')){
      final week=DateTime.now().subtract(const Duration(days:7));final rows=await db.sessions();
      final n=rows.where((x)=>DateTime.parse(x['startedAt']).isAfter(week)).fold<int>(0,(a,x)=>a+(x['durationMinutes'] as int));
      return 'You logged ${(n/60).toStringAsFixed(1)} study hours in the last seven days.';
    }
    if(s.contains('class')&&(s.contains('tomorrow')||s.contains('today'))){
      final day=DateTime.now().add(Duration(days:s.contains('tomorrow')?1:0));
      final rows=(await db.all('class')).where((x)=>sameDay(dateOf(x['startAt']),day)).toList();
      if(rows.isEmpty)return 'No classes are saved for ${DateFormat('EEEE').format(day)}.';
      return rows.map((x)=>'• ${x['title']} — ${x['startAt']==null?'time not set':DateFormat('h:mm a').format(DateTime.parse(x['startAt']))}').join('\n');
    }
    if(s.startsWith('add task ')||s.startsWith('create task ')){
      final title=raw.substring(raw.indexOf(' ')+1).replaceFirst(RegExp(r'^(task )',caseSensitive:false),'').trim();
      if(title.isEmpty)return 'Please provide a task title.';
      await db.save({'id':uuid.v4(),'kind':'task','title':title,'priority':'Medium','status':'Pending','completed':0});
      return 'Added “$title” to your tasks.';
    }
    if(s.contains('study plan'))return 'Add subjects, topics and exam dates in Planner. Adaptive study-plan generation requires the AI service integration and is not enabled in this offline build.';
    return 'I can show pending tasks, report study time, look up today/tomorrow classes and create simple tasks. Advanced natural-language actions need the optional secure AI backend.';
  }
}

class FocusPage extends StatefulWidget{
  const FocusPage({super.key,required this.db});final NexoraDb db;
  @override State<FocusPage> createState()=>_FocusPageState();
}
class _FocusPageState extends State<FocusPage>{
  int minutes=25,left=1500;bool running=false;Timer? timer;
  final subject=TextEditingController(),note=TextEditingController();
  void start(){if(running)return;setState(()=>running=true);timer=Timer.periodic(const Duration(seconds:1),(t){
    if(left<=1){t.cancel();setState((){left=0;running=false;});finish();}
    else setState(()=>left--);
  });}
  void pause(){timer?.cancel();setState(()=>running=false);}
  Future<void> finish()async{
    await widget.db.addSession(subject.text.trim(),minutes,note.text.trim());
    if(mounted)showDialog(context:context,builder:(c)=>AlertDialog(title:const Text('Session complete'),
      content:Text('$minutes minutes saved.'),actions:[FilledButton(onPressed:()=>Navigator.pop(c),child:const Text('Done'))]));
  }
  @override void dispose(){timer?.cancel();subject.dispose();note.dispose();super.dispose();}
  @override Widget build(BuildContext context){
    final time='${(left~/60).toString().padLeft(2,'0')}:${(left%60).toString().padLeft(2,'0')}';
    return Scaffold(appBar:AppBar(title:const Text('Focus mode')),body:ListView(padding:const EdgeInsets.all(22),children:[
      const SizedBox(height:20),const Center(child:Text('FOCUS ON ONE THING',style:TextStyle(color:muted,letterSpacing:1.5))),
      const SizedBox(height:25),Center(child:Text(time,style:const TextStyle(fontSize:58,fontWeight:FontWeight.w900))),
      const SizedBox(height:20),TextField(controller:subject,decoration:const InputDecoration(labelText:'Subject')),
      const SizedBox(height:10),TextField(controller:note,decoration:const InputDecoration(labelText:'Session notes')),
      const SizedBox(height:14),DropdownButtonFormField<int>(value:minutes,decoration:const InputDecoration(labelText:'Focus duration'),
        items:[15,20,25,30,45,50,60,90].map((v)=>DropdownMenuItem(value:v,child:Text('$v minutes'))).toList(),
        onChanged:running?null:(v)=>setState((){minutes=v??25;left=minutes*60;})),
      const SizedBox(height:18),Row(children:[
        Expanded(child:FilledButton.icon(onPressed:running?pause:start,icon:Icon(running?Icons.pause:Icons.play_arrow),label:Text(running?'Pause':'Start'))),
        const SizedBox(width:8),OutlinedButton(onPressed:()=>setState((){timer?.cancel();running=false;left=minutes*60;}),child:const Text('Reset')),
      ]),
    ]));
  }
}

class SettingsPage extends StatelessWidget{
  const SettingsPage({super.key,required this.db,required this.reminders,required this.light,required this.onTheme});
  final NexoraDb db;final ReminderService reminders;final bool light;final ValueChanged<bool> onTheme;
  Future<void> export(BuildContext c)async{
    final raw=await db.exportBackup();final dir=await getTemporaryDirectory();
    final f=File(p.join(dir.path,'nexora-backup-${DateFormat('yyyyMMdd-HHmm').format(DateTime.now())}.json'));
    await f.writeAsString(raw);await Share.shareXFiles([XFile(f.path)],text:'NEXORA backup');
  }
  Future<void> restore(BuildContext c)async{
    final pick=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['json'],withData:true);
    if(pick==null)return;
    try{final bytes=pick.files.single.bytes;final path=pick.files.single.path;
      await db.importBackup(bytes!=null?utf8.decode(bytes):await File(path!).readAsString());
      if(c.mounted)ScaffoldMessenger.of(c).showSnackBar(const SnackBar(content:Text('Backup restored.')));
    }catch(e){if(c.mounted)ScaffoldMessenger.of(c).showSnackBar(SnackBar(content:Text('Restore failed: $e')));}
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Profile & settings')),
    body:ListView(padding:const EdgeInsets.all(15),children:[
      const Card(child:ListTile(leading:CircleAvatar(child:Icon(Icons.school)),title:Text('Student profile'),subtitle:Text('Local student workspace'))),
      Card(child:SwitchListTile(value:light,onChanged:onTheme,title:const Text('Light theme'),secondary:const Icon(Icons.light_mode))),
      Card(child:ListTile(leading:const Icon(Icons.backup),title:const Text('Export backup'),onTap:()=>export(context))),
      Card(child:ListTile(leading:const Icon(Icons.restore),title:const Text('Restore backup'),onTap:()=>restore(context))),
      Card(child:ListTile(leading:const Icon(Icons.insights),title:const Text('Study analytics'),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>AnalyticsPage(db:db))))),
      Card(child:ListTile(leading:const Icon(Icons.notifications),title:const Text('Notification settings'),subtitle:const Text('Manage app permissions in Android Settings.'))),
      Card(child:ListTile(leading:const Icon(Icons.delete_sweep),title:const Text('Clear all data'),onTap:()async{
        final yes=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Clear all data?'),
          content:const Text('This permanently deletes all local NEXORA records and study sessions.'),
          actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),
            FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Clear'))]));
        if(yes==true){await db.clear();await reminders.cancelAll();if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Data cleared.')));}
      })),
      const Padding(padding:EdgeInsets.all(18),child:Text('NEXORA · Ad-free · Local-first',textAlign:TextAlign.center,style:TextStyle(color:muted))),
    ]));
}
class AnalyticsPage extends StatefulWidget{
  const AnalyticsPage({super.key,required this.db});final NexoraDb db;
  @override State<AnalyticsPage> createState()=>_AnalyticsPageState();
}
class _AnalyticsPageState extends State<AnalyticsPage>{
  List<Map<String,dynamic>> rows=[];int total=0,done=0,count=0;
  @override void initState(){super.initState();load();}
  Future<void> load()async{rows=await widget.db.sessions();total=await widget.db.totalMinutes();final t=await widget.db.all('task');
    count=t.length;done=t.where((x)=>x['completed']==1).length;if(mounted)setState((){});}
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Study analytics')),
    body:ListView(padding:const EdgeInsets.all(15),children:[
      Row(children:[Expanded(child:Metric(value:'${(total/60).toStringAsFixed(1)}h',label:'Total study time',icon:Icons.timer,color:teal)),
        const SizedBox(width:10),Expanded(child:Metric(value:'$done/$count',label:'Tasks completed',icon:Icons.task_alt,color:purple))]),
      const SizedBox(height:18),const Text('Recent sessions',style:TextStyle(fontSize:17,fontWeight:FontWeight.w800)),
      if(rows.isEmpty)const Hint(text:'Finish a focus session to see your study history.')
      else ...rows.take(40).map((r)=>Card(child:ListTile(leading:const Icon(Icons.timer,color:teal),
        title:Text((r['subject']??'Study session').toString().isEmpty?'Study session':r['subject']),
        subtitle:Text(DateFormat('d MMM, h:mm a').format(DateTime.parse(r['startedAt']))),
        trailing:Text('${r['durationMinutes']} min')))),
    ]));
}
class EmptyPage extends StatelessWidget{
  const EmptyPage({super.key,required this.title,required this.subtitle});final String title,subtitle;
  @override Widget build(BuildContext context)=>Center(child:Padding(padding:const EdgeInsets.all(28),child:Column(mainAxisSize:MainAxisSize.min,children:[
    const Icon(Icons.inbox_outlined,size:52,color:purple),const SizedBox(height:12),
    Text(title,style:const TextStyle(fontSize:19,fontWeight:FontWeight.w800)),const SizedBox(height:5),
    Text(subtitle,textAlign:TextAlign.center,style:const TextStyle(color:muted)),
  ])));
}
