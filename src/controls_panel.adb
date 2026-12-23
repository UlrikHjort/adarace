--  AdaRace: a driving simulator in Ada
--  Copyright (c) 2026 Ulrik Hørlyk Hjort
--  SPDX-License-Identifier: MIT
--
with Glib;
with Gtk.Adjustment;
with Gtk.Box;
with Gtk.Button;
with Gtk.Enums;
with Gtk.Grid;
with Gtk.Label;
with Gtk.Scale;
with Gtk.Widget;

with Controls;

package body Controls_Panel is

   use Glib;
   use Gtk.Button;
   use type Wheel.Button;

   Closed : Closer;
   Box : Gtk.Box.Gtk_Box;
   Key_Buttons, Pad_Buttons : array (Controls.Action) of Gtk_Button;
   Note : Gtk.Label.Gtk_Label;
   type Slider is (Dead, Fine, Gain, Speed);
   Sliders : array (Slider) of Gtk.Scale.Gtk_Scale;
   Shown : Boolean := False;
   Filling : Boolean := False;

   type Want_Kind is (Nothing, A_Key, A_Button);
   Want : Want_Kind := Nothing;
   Want_For : Controls.Action := Controls.Action'First;

   Usual : constant String :=
     "Click a key or a button, then press the new one. One already in use changes places.";

   procedure Fill is
   begin
      Filling := True;
      for A in Controls.Action loop
         Key_Buttons (A).Set_Label (Controls.Key_Name (Controls.Key_Of (A)));
         if Controls.Has_Button (A) then
            Pad_Buttons (A).Set_Label (Controls.Button_Name (A));
         end if;
      end loop;
      Sliders (Dead).Set_Value (Gdouble (Controls.Dead_Zone));
      Sliders (Fine).Set_Value (Gdouble (Controls.Fineness));
      Sliders (Gain).Set_Value (Gdouble (Controls.Wheel_Gain));
      Sliders (Speed).Set_Value (Gdouble (Controls.Key_Speed));
      Filling := False;
   end Fill;

   procedure Stop_Waiting (Text : String := Usual) is
   begin
      Want := Nothing;
      Note.Set_Text (Text);
      Fill;
   end Stop_Waiting;

   procedure Clicked (Self : access Gtk_Button_Record'Class) is
   begin
      Stop_Waiting;
      for A in Controls.Action loop
         if Gtk_Button (Self) = Key_Buttons (A) then
            Want := A_Key;
            Want_For := A;
            Self.Set_Label ("press a key");
            Note.Set_Text (Controls.Title (A) & ": press the key for it, or Esc to leave it.");
         elsif Controls.Has_Button (A) and then Gtk_Button (Self) = Pad_Buttons (A) then
            Want := A_Button;
            Want_For := A;
            Self.Set_Label ("press a button");
            Note.Set_Text (Controls.Title (A)
                           & ": press the button on the wheel or controller, or Esc to leave it.");
         end if;
      end loop;
   end Clicked;

   function Waiting return Boolean is (Want /= Nothing);

   procedure Take_Key (Key : Natural) is
   begin
      if Key = 16#FF1B# then
         if Waiting then
            Stop_Waiting;
         else
            Close;
         end if;
      elsif Want = A_Key then
         if Controls.Key_Free (Key) then
            Controls.Set_Key (Want_For, Key);
            Stop_Waiting;
         else
            Note.Set_Text (Controls.Key_Name (Controls.Plain (Key))
                           & " has a fixed job in the game: choose another, or Esc.");
         end if;
      end if;
   end Take_Key;

   procedure Take_Button (B : Wheel.Button) is
   begin
      if Want = A_Button then
         if Controls.Button_Free (B) then
            Controls.Set_Button (Want_For, B);
            Stop_Waiting;
         else
            Note.Set_Text ("That button has a fixed job in the game: choose another, or Esc.");
         end if;
      elsif B = Wheel.Circle and then Want = Nothing then
         Close;
      end if;
   end Take_Button;

   procedure Moved (Self : access Gtk.Adjustment.Gtk_Adjustment_Record'Class) is
      pragma Unreferenced (Self);
      function V (S : Slider) return Integer is (Integer (Sliders (S).Get_Value));
   begin
      if not Filling then
         Controls.Dead_Zone := V (Dead);
         Controls.Fineness := V (Fine);
         Controls.Wheel_Gain := V (Gain);
         Controls.Key_Speed := V (Speed);
      end if;
   end Moved;

   procedure Factory (Self : access Gtk_Button_Record'Class) is
      pragma Unreferenced (Self);
   begin
      Controls.Defaults;
      Stop_Waiting;
   end Factory;

   procedure Close is
   begin
      Want := Nothing;
      Shown := False;
      Box.Hide;
      Closed.all;
   end Close;

   procedure Close_Clicked (Self : access Gtk_Button_Record'Class) is
      pragma Unreferenced (Self);
   begin
      Close;
   end Close_Clicked;

   procedure Hide_At_Start is
   begin
      Box.Hide;
   end Hide_At_Start;

   procedure Open is
   begin
      Shown := True;
      Stop_Waiting;
      Box.Show;
   end Open;

   function Is_Open return Boolean is (Shown);

   procedure Build (Over : not null access Gtk.Overlay.Gtk_Overlay_Record'Class;
                    On_Close : Closer)
   is
      Grid, Steering : Gtk.Grid.Gtk_Grid;
      Row_Box : Gtk.Box.Gtk_Box;
      Done, Reset : Gtk_Button;

      procedure Text (G : Gtk.Grid.Gtk_Grid; S : String; X, Y : Gint; Head : Boolean := False) is
         L : Gtk.Label.Gtk_Label;
      begin
         Gtk.Label.Gtk_New (L, S);
         L.Set_Halign (if Head then Gtk.Widget.Align_Start else Gtk.Widget.Align_End);
         G.Attach (L, X, Y);
      end Text;

      procedure Title (S : String) is
         L : Gtk.Label.Gtk_Label;
      begin
         Gtk.Label.Gtk_New (L, S);
         L.Set_Name ("sub");
         L.Set_Halign (Gtk.Widget.Align_Start);
         Box.Pack_Start (L, False, False);
      end Title;

      procedure Slide (S : Slider; Label : String; Lo, Hi : Gdouble; Row : Gint) is
      begin
         Text (Steering, Label, 0, Row);
         Gtk.Scale.Gtk_New_With_Range
           (Sliders (S), Gtk.Enums.Orientation_Horizontal, Lo, Hi, 1.0);
         Sliders (S).Set_Hexpand (True);
         Steering.Attach (Sliders (S), 1, Row);
      end Slide;

      Half : constant := (Controls.Action'Pos (Controls.Action'Last) + 2) / 2;
   begin
      Closed := On_Close;
      Gtk.Box.Gtk_New_Vbox (Box, False, 10);
      Box.Set_Name ("menu");
      Box.Set_Halign (Gtk.Widget.Align_Center);
      Box.Set_Valign (Gtk.Widget.Align_Center);

      Title ("KEYS AND BUTTONS");
      Gtk.Grid.Gtk_New (Grid);
      Grid.Set_Row_Spacing (2);
      Grid.Set_Column_Spacing (12);
      Box.Pack_Start (Grid, False, False);
      for C in Gint range 0 .. 1 loop
         Text (Grid, "Key", C * 3 + 1, 0, Head => True);
         Text (Grid, "Wheel / controller", C * 3 + 2, 0, Head => True);
      end loop;
      for A in Controls.Action loop
         declare
            I : constant Natural := Controls.Action'Pos (A);
            X : constant Gint := Gint (I / Half) * 3;
            Y : constant Gint := Gint (I mod Half) + 1;
         begin
            Text (Grid, Controls.Title (A), X, Y);
            Gtk_New (Key_Buttons (A), "");
            Key_Buttons (A).On_Clicked (Clicked'Access);
            Grid.Attach (Key_Buttons (A), X + 1, Y);
            if Controls.Has_Button (A) then
               Gtk_New (Pad_Buttons (A), "");
               Pad_Buttons (A).On_Clicked (Clicked'Access);
               Grid.Attach (Pad_Buttons (A), X + 2, Y);
            end if;
         end;
      end loop;
      Gtk.Label.Gtk_New (Note, Usual);
      Note.Set_Name ("wheel");
      Note.Set_Halign (Gtk.Widget.Align_Start);
      Box.Pack_Start (Note, False, False);

      Title ("STEERING");
      Gtk.Grid.Gtk_New (Steering);
      Steering.Set_Row_Spacing (2);
      Steering.Set_Column_Spacing (14);
      Box.Pack_Start (Steering, False, False);
      Slide (Dead, "Controller: dead zone in the middle %", 0.0, 30.0, 0);
      Slide (Fine, "Controller: finer near the middle %", 0.0, 100.0, 1);
      Slide (Gain, "Wheel: steering for the same turn %", 50.0, 200.0, 2);
      Slide (Speed, "Keys: how fast they steer %", 50.0, 200.0, 3);
      for S of Sliders loop
         S.Get_Adjustment.On_Value_Changed (Moved'Access);
      end loop;

      Gtk.Box.Gtk_New_Hbox (Row_Box, True, 10);
      Gtk_New (Reset, "Factory settings");
      Reset.On_Clicked (Factory'Access);
      Row_Box.Pack_Start (Reset);
      Gtk_New (Done, "Back (Esc)");
      Done.On_Clicked (Close_Clicked'Access);
      Row_Box.Pack_Start (Done);
      Box.Pack_Start (Row_Box, False, False);
      Over.Add_Overlay (Box);
   end Build;

end Controls_Panel;
