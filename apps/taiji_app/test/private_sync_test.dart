import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/private_sync.dart';

void main(){
  test('private sync accepts only clean HTTPS tailnet service URLs',(){
    expect(privateSyncUri('https://demo.tailnet.ts.net/').host,'demo.tailnet.ts.net');
    for(final value in ['http://demo.tailnet.ts.net','https://public.example.com','https://person:secret@demo.tailnet.ts.net/','https://demo.tailnet.ts.net/?key=x']){
      expect(()=>privateSyncUri(value),throwsFormatException);
    }
  });
}
