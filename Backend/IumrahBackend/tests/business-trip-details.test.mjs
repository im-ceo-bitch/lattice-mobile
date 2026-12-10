import test from 'node:test';
import assert from 'node:assert/strict';
import { staffTripDetails, savedDisplayDetails } from '../core/lib/business-trip-details.js';
const snapshot={input:{startDate:'2026-12-10',endDate:'2026-12-12',travelers:{adults:5,children:1,infants:0,rooms:2}},route:{originCode:'TAS',outboundDestination:'JED',returnOrigin:'MED'},stay:{totalNights:2,makkahNights:2},hotelNames:{makkah:'Selected hotel',madinah:''},selectionDetails:{flight:{airline:'Carrier A / Carrier B',outboundOrigin:'TAS',outboundDestination:'JED',outboundDate:'2026-12-10',outboundDepartureTime:'2026-12-10T02:50:00Z',outboundArrivalTime:'2026-12-10T09:40:00Z',returnOrigin:'MED',returnDestination:'TAS',returnDate:'2026-12-12'},makkahHotel:{id:'h1',name:'Selected hotel',checkIn:'2026-12-10',checkOut:'2026-12-12',stars:4}},bookingScope:{makkahRoom:'r1',rooms:[{id:'1',hotelId:'h1',roomId:'r1',adults:3,children:[]}]},includedServices:['flight','makkahHotel','transfer','visa','accompaniment'],customization:{accompaniment:true,preferredGuideID:'g1',guideMeetingPoint:'hotel'},perPilgrimUsd:1310};
const report={client:{components:[{code:'flight_roundtrip',label:'Round trip',amountUsd:4722},{code:'makkah_hotel',label:'Hotel',amountUsd:312.2},{code:'transfers',label:'Трансфер · Kia Carnival',amountUsd:1003.37},{code:'visa',label:'Визы',amountUsd:720}]},internal:{secret:'never return'}};
test('historical saved package exposes the stored route and hotel without inventing flight numbers',()=>{
 const v=staffTripDetails(snapshot,report);assert.equal(v.adults,5);assert.equal(v.children,1);assert.equal(v.perPilgrimUsd,1310);
 assert.deepEqual(v.cards.find(x=>x.id==='outbound').route,{origin:'TAS',destination:'JED',departure:'2026-12-10T02:50:00Z',arrival:'2026-12-10T09:40:00Z'});
 assert.equal(v.cards.find(x=>x.id==='inbound').route.origin,'MED');assert.equal(v.cards.find(x=>x.id==='outbound').segments.length,0);
 assert.equal(v.cards.find(x=>x.id==='makkah').subtitle,'Selected hotel');assert.ok(v.cards.find(x=>x.id==='makkah').fields.some(f=>f.value==='r1'));assert.ok(!v.cards.some(x=>x.id==='madinah'));
 assert.equal(v.cards.find(x=>x.id==='transfer').subtitle,'Трансфер · Kia Carnival');assert.equal(v.cards.filter(x=>x.prices.some(p=>p.amountUsd===4722)).length,1);
 assert.ok(!JSON.stringify(v).includes('never return'));
});
test('new snapshots preserve selected segments and meals, not tokens or arbitrary trace',()=>{
 const display=savedDisplayDetails({outbound:{airline:'Carrier A',flightNumbers:'HY 337',segments:[{flightNumber:'HY 337',airline:'Carrier A',cabin:'Economy',token:'SECRET',supplierCost:1}]},makkahHotel:{roomId:'r1',roomName:'Triple',secret:'SECRET'},nuiteeRooms:[{id:'1',hotelId:'h1',roomId:'r1',meals:{breakfast:true,lunch:false},offerId:'SECRET'}],quoteId:'SECRET'});
 assert.ok(!JSON.stringify(display).includes('SECRET'));
 const v=staffTripDetails(snapshot,report,display);assert.equal(v.cards.find(x=>x.id==='outbound').segments[0].flightNumber,'HY 337');
 assert.ok(v.cards.find(x=>x.id==='makkah').fields.some(f=>f.value==='Triple'));assert.ok(v.cards.find(x=>x.id==='makkah').fields.some(f=>f.value==='Завтрак'));
});
test('manual legs and room names remain visible',()=>{
 const v=staffTripDetails({...snapshot,manualDetails:{outbound:[{airline:'Manual air',number:'XY 123',origin:'TAS',destination:'JED'}],makkah:{room:'Double',meals:'Breakfast',rooms:2},vehicle:'Van'}},report);
 assert.equal(v.cards.find(x=>x.id==='outbound').segments[0].flightNumber,'XY 123');assert.ok(v.cards.find(x=>x.id==='makkah').fields.some(f=>f.value==='Double'));assert.ok(v.cards.find(x=>x.id==='transfer').fields.some(f=>f.value==='Van'));
});
test('does not claim unselected services or invent data for empty historical snapshot',()=>{
 const v=staffTripDetails({},null);assert.deepEqual(v.cards,[]);assert.equal(v.rooms,null);
});
