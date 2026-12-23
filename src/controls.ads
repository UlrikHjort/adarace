--  AdaRace: a driving simulator in Ada
--  Copyright (c) 2026 Ulrik Hørlyk Hjort
--  SPDX-License-Identifier: MIT
--
--  Which key and which button does what, and how the steering answers: the
--  player's own choices, kept with the menu's in ~/.adaracerc.

with Wheel;

package Controls is

   type Action is
     (Steer_Left, Steer_Right, Throttle, Brake, Handbrake, Shift_Up, Shift_Down, Reverse_Gear,
      Rewind, Reset, Camera, Look_Back, Look_Left, Look_Right, Mirror, Ghost, Panels,
      Driving_Line, Voice, Mark);

   --  What a button of the wheel or controller can be given too.  Steering,
   --  pedals, paddles and handbrake have theirs already.
   function Has_Button (A : Action) return Boolean is
     (A in Rewind .. Look_Back | Mirror .. Mark);

   function Title (A : Action) return String;

   --  Keys, by their GDK number (letters: the small one)
   function Plain (Key : Natural) return Natural is
     (if Key in 65 .. 90 then Key + 32 else Key);
   --  The same key with Shift or Caps Lock

   function Key_Of (A : Action) return Natural;
   function Key_Name (Key : Natural) return String;
   procedure Find_Key (Key : Natural; A : out Action; Found : out Boolean);
   function Key_Free (Key : Natural) return Boolean;
   --  May be chosen: not one of the fixed ones (Esc, Enter, F-keys, + - [ ] P)

   procedure Set_Key (A : Action; Key : Natural);
   --  If another action had it, that one takes this one's old key

   --  Buttons
   function Button_Free (B : Wheel.Button) return Boolean;
   function Has (A : Action; B : Wheel.Button) return Boolean;
   function Button_Name (A : Action) return String;   --  "-" if none
   procedure Find_Button (B : Wheel.Button; A : out Action; Found : out Boolean);
   procedure Set_Button (A : Action; B : Wheel.Button);

   --  How the steering answers, in percent
   Dead_Zone  : Integer := 10 with Atomic;   --  of the stick, 0 .. 30
   Fineness   : Integer := 55 with Atomic;   --  the stick near its middle, 0 even .. 100
   Wheel_Gain : Integer := 100 with Atomic;  --  the wheel: 200 turns half as far, 50 .. 200
   Key_Speed  : Integer := 100 with Atomic;  --  steering on the keys, 50 .. 200

   procedure Defaults;

   --  To and from the file, a name and a number for each
   procedure Write (Item : not null access procedure (Name : String; V : Integer));
   procedure Read (Name : String; V : Integer);
   --  Names it does not know, and values that cannot be, are passed over

end Controls;
